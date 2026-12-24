import Foundation

public extension LocalBackend {
    /// The delete a person asked for: everything that can go goes, and the first item that could not
    /// is what the error names (Oleg's rule, 2026-12-24).
    ///
    /// `FileManager.removeItem` without a delegate stops at the first refusal with whatever it had
    /// reached already gone, so what was left depended on the order the disk listed things in. With one
    /// that says to proceed it carries on past each refusal and returns without throwing, which is why
    /// the recorder is asked afterwards (probed 2026-12-24; 20 000 files took 0.66 s against 0.60 s).
    ///
    /// **A folder that cannot go itself is left whole**, whether it is locked or its permissions, or
    /// those of the folder it is in, keep it there (Oleg's rule, 2026-12-24). Unlinking looks only at
    /// the item and the folder it is directly in, so the same pass would otherwise empty such a folder
    /// and then fail to remove it. macOS's own rule on Documents and Desktop is one of those.
    func removeAsMuchAsPossible(at path: VFSPath) throws {
        if case let .locked(item) = PermissionRefusal.notPermitted(at: [path]) {
            throw VFSError.permissionDenied(path, refusedBy: .locked(item))
        }
        let recorder = DeleteRefusalRecorder(root: path)
        let manager = FileManager()
        manager.delegate = recorder // held weakly
        let result = withExtendedLifetime(recorder) {
            Result { try manager.removeItem(atPath: path.path) }
        }
        if let first = recorder.first { throw first }
        if case let .failure(error) = result { throw Self.mapCocoaError(error, path: path) }
    }
}

/// Tells a delete to leave what cannot go and carry on past what refuses, and keeps the first refusal.
///
/// Only the first is kept because the ones after it are mostly echoes: every folder above an item that
/// stayed is refused too, for not being empty, and Cocoa reports that as `EPERM`.
private final class DeleteRefusalRecorder: NSObject, FileManagerDelegate {
    private let root: VFSPath
    /// On a network volume the permissions are the server's, so nothing is decided from them here and
    /// the server is asked to delete, as before.
    private let checksPermissions: Bool
    /// `root` as Cocoa spells it, with every link on the way resolved: `/private/var/…` for a folder
    /// asked for as `/var/…`. The root is the first item it asks about.
    private var resolvedRoot: String?
    private(set) var first: VFSError?

    init(root: VFSPath) {
        self.root = root
        checksPermissions = PermissionRefusal.isOnLocalVolume(root.path)
    }

    /// The item at `path`, spelled from the root that was asked for.
    private func item(at path: String) -> VFSPath {
        guard let resolvedRoot, path.hasPrefix(resolvedRoot) else { return .local(path) }
        return .local(root.path + path.dropFirst(resolvedRoot.count))
    }

    func fileManager(_: FileManager, shouldRemoveItemAtPath path: String) -> Bool {
        resolvedRoot = resolvedRoot ?? path
        let item = item(at: path)
        guard let refusal = refusalKnownBeforehand(at: path, item: item) else { return true }
        first = first ?? .permissionDenied(item, refusedBy: refusal)
        return false
    }

    /// Why the item at `path` cannot go, where that can be told before anything in it is touched. Only
    /// a folder's permissions are asked about: a file that is refused has lost nothing by being tried.
    private func refusalKnownBeforehand(at path: String, item: VFSPath) -> PermissionRefusal? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        if BSDFileFlags(rawValue: info.st_flags).blocksModification { return .locked(item) }
        guard checksPermissions, info.st_mode & S_IFMT == S_IFDIR,
              PermissionRefusal.refusesByPermissions(_DELETE_OK, at: path)
        else {
            return nil
        }
        return .itemPermissions
    }

    func fileManager(
        _: FileManager,
        shouldProceedAfterError error: Error,
        removingItemAtPath path: String
    ) -> Bool {
        guard first == nil else { return true }
        let item = item(at: path)
        let refusal = LocalBackend.mapCocoaError(error, path: item)
        // Something inside that went by itself meanwhile is what the delete wanted.
        if refusal != .notFound(item) || item == root { first = refusal }
        return true
    }
}
