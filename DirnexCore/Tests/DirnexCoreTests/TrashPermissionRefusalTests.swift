import Foundation
import Testing

@testable import DirnexCore

/// Permissions that keep an item out of the Trash are named as the cause, where they used to be taken
/// for macOS privacy protection and answered with Full Disk Access (found 2026-12-24).
@Suite("Trash refused by permissions")
struct TrashPermissionRefusalTests {
    /// The one error `trashItem` gives for a lock, a mode and an ACL alike.
    private static let trashError = NSError(
        domain: NSCocoaErrorDomain,
        code: NSFileWriteNoPermissionError,
        userInfo: [NSUnderlyingErrorKey: NSError(domain: NSOSStatusErrorDomain, code: -5000)]
    )

    /// The real call, as F8 makes it. It is refused, so nothing reaches this Mac's Trash.
    @Test("F8 on an item in a folder this account can't write to is the permissions, not a grant")
    func trashFromAReadOnlyFolder() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let folder = try tree.makeDir("closed")
        try tree.makeDir("closed/sub")
        try tree.writeFile("closed/a.txt", contents: "a")
        #expect(chmod(folder, 0o555) == 0)
        defer { chmod(folder, 0o755) }

        for name in ["closed/a.txt", "closed/sub"] {
            let item = tree.vfsPath(name)
            #expect(throws: VFSError.permissionDenied(item, refusedBy: .itemPermissions)) {
                try LocalBackend().trashItem(at: item)
            }
        }
    }

    /// Its parent would let it go, and a permanent delete works. Only the move needs to write to it.
    @Test("F8 on a read-only folder is the folder's own permissions")
    func trashAReadOnlyFolder() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let folder = try tree.makeDir("readonly")
        #expect(chmod(folder, 0o555) == 0)
        defer { chmod(folder, 0o755) }

        let item = tree.vfsPath("readonly")
        #expect(throws: VFSError.permissionDenied(item, refusedBy: .itemPermissions)) {
            try LocalBackend().trashItem(at: item)
        }
    }

    /// A refusal the permissions do not explain keeps the Full Disk Access advice: privacy
    /// protection and a sync client's folder both give this error on an item that could be deleted.
    /// The links are the control for asking about the link rather than what it points at.
    @Test("a refused Trash move is only the permissions when they refuse it")
    func trashRefusalNeedsThePermissionsToRefuse() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let closed = try tree.makeDir("closed")
        let target = try tree.writeFile("closed/target.txt", contents: "t")
        let free = try tree.writeFile("free.txt", contents: "f")
        let links = FileManager.default
        try links.createSymbolicLink(atPath: tree.path("to-closed"), withDestinationPath: target)
        try links.createSymbolicLink(atPath: closed + "/to-free", withDestinationPath: free)
        #expect(chmod(free, 0) == 0)
        #expect(chmod(closed, 0o555) == 0)
        defer { chmod(closed, 0o755) }

        let expected: [(String, PermissionRefusal)] = [
            ("free.txt", .unattributed), ("to-closed", .unattributed), ("gone.txt", .unattributed),
            ("closed/target.txt", .itemPermissions), ("closed/to-free", .itemPermissions)
        ]
        for (name, refusal) in expected {
            let item = tree.vfsPath(name)
            let mapped = LocalBackend.trashFailure(Self.trashError, path: item)
            #expect(mapped == .permissionDenied(item, refusedBy: refusal), "\(name)")
        }
    }
}
