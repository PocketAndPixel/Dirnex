import Foundation

/// What refused a ``VFSError/permissionDenied(_:refusedBy:)``, where the backend could tell.
///
/// A local refusal arrives as one of two errnos, and they call for different advice. `EACCES` is
/// the item's own permissions — its owner, its mode bits or an ACL — while macOS privacy protection
/// (TCC) refuses with `EPERM`. Measured 2026-10-30 from a probe app launched with `open`, so it was
/// its own responsible process rather than borrowing the shell's grant: `opendir`, `open` and
/// `access` on `~/Library/Mail`, `~/Library/Safari` and the TCC database all failed `EPERM`, while
/// another account's `drwx------` Documents failed `EACCES` (the shell, which has the grant, got
/// the same `EACCES` there). Full Disk Access lifts only the `EPERM`, and an administrator's
/// account gets the `EACCES` too until something acts as root.
public enum PermissionRefusal: Sendable, Equatable {
    /// Not established: a server's refusal, an `EPERM` no lock explains, or a Cocoa error with no
    /// errno under it. Such an `EPERM` stays here because TCC is only its most likely cause on a
    /// local disk, not its only one: `chown` to another user fails with it too.
    case unattributed
    /// The item's own permissions refused (`EACCES`). No grant to this app changes them; the
    /// owner, or an administrator acting as root, can.
    case itemPermissions
    /// The item, or the folder it is in, is locked: Finder's Locked (`UF_IMMUTABLE`) or the root-only
    /// `SF_IMMUTABLE`. The payload is whichever of the two carries the flag, so the sentence can name
    /// it. Read off the flags at the failure, since the errno is the same `EPERM` TCC gives
    /// (``notPermitted(at:flags:)``).
    case locked(VFSPath)
    /// A folder could not be deleted because something inside it is locked, however deep. The payload is
    /// the first such item, and `hasMore` says whether it is the only one, so the sentence does not send
    /// the user to unlock one item when several are in the way (``notDeletable(_:)``).
    case containsLocked(VFSPath, hasMore: Bool)
}

extension PermissionRefusal {
    /// What refused an `EPERM`, or Cocoa's write refusal, on this Mac's disk: ``locked(_:)`` when one of
    /// `paths` or the folder it is in is locked, and ``unattributed`` otherwise.
    ///
    /// Measured 2026-10-30 on `chflags uchg` fixtures: a create, a `mkdir`, a rename and an unlink
    /// inside a locked folder, a rename, an unlink and a write of a locked file, and a move *into* a
    /// locked folder all failed `EPERM`, while `FileManager.trashItem` failed with Cocoa's 513 over an
    /// OSStatus (-5000) and no errno at all. So the folder is checked as well as the item, and a move
    /// passes both of its ends: the folder that refuses one is the destination's.
    ///
    /// A path on another backend is never looked up here, whatever its spelling.
    static func notPermitted(
        at paths: [VFSPath],
        flags: (String) -> BSDFileFlags? = Self.flags(at:)
    ) -> PermissionRefusal {
        for path in paths where path.backend == .local {
            for candidate in [path, path.parent].compactMap(\.self)
                where flags(candidate.path)?.blocksModification == true {
                return .locked(candidate)
            }
        }
        return .unattributed
    }

    /// What refused deleting everything at `path`: ``notPermitted(at:flags:)``'s answer, or else
    /// ``containsLocked(_:hasMore:)`` when the item is a folder with something locked inside.
    ///
    /// Reported 2026-12-24 on a folder holding two locked ones. `FileManager.removeItem` stops at the
    /// first item it cannot remove and names only the path it was given, over the same `EPERM`, so the
    /// tree has to be walked to learn what stopped it. The walk ends at the second locked item. It
    /// leaves a network volume alone, where the refusal is the server's and every folder is a round
    /// trip, and does not enter a folder whose listing is still in the cloud, which would fetch it.
    static func notDeletable(_ path: VFSPath) -> PermissionRefusal {
        let refusal = notPermitted(at: [path])
        guard refusal == .unattributed, path.backend == .local, isOnLocalVolume(path.path) else {
            return refusal
        }
        let locked = lockedItems(inside: path.path, limit: 2)
        guard let first = locked.first else { return .unattributed }
        return .containsLocked(.local(first), hasMore: locked.count > 1)
    }

    /// What refused moving `path` to the Trash: ``notPermitted(at:flags:)``'s answer, or else
    /// ``itemPermissions`` when the item's own permissions, or its folder's, do not let it leave.
    ///
    /// `trashItem` gives a lock, a mode and an ACL one and the same error, with no errno (probed
    /// 2026-12-24), so the kernel is asked instead: `EACCES` is a permission, and `EPERM` a lock or
    /// privacy protection, as above. A folder has to be writable itself as well, since a move changes
    /// its `..`, while a delete does not ask for that. A symlink is asked about as the link it is.
    static func notTrashable(_ path: VFSPath) -> PermissionRefusal {
        let refusal = notPermitted(at: [path])
        guard refusal == .unattributed, path.backend == .local else { return refusal }
        var info = stat()
        guard lstat(path.path, &info) == 0 else { return .unattributed }
        let isFolder = info.st_mode & S_IFMT == S_IFDIR
        let refused = refusesByPermissions(_DELETE_OK, at: path.path)
            || (isFolder && refusesByPermissions(_APPEND_OK, at: path.path))
        return refused ? .itemPermissions : .unattributed
    }

    /// Whether the kernel refuses `access` (`_DELETE_OK` and the like) to the item at `path`, a symlink
    /// as the link it is, because of permissions: the item's own, or the folder's it is in.
    static func refusesByPermissions(_ access: Int32, at path: String) -> Bool {
        faccessat(AT_FDCWD, path, access, AT_SYMLINK_NOFOLLOW) != 0 && errno == EACCES
    }

    /// Up to `limit` locked items inside the folder at `root`, a folder ahead of what it holds. Empty
    /// for anything that is not a folder; a symlink is never followed.
    private static func lockedItems(inside root: String, limit: Int) -> [String] {
        guard let cRoot = strdup((root as NSString).fileSystemRepresentation) else { return [] }
        defer { free(cRoot) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [cRoot, nil]
        let options = FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV
        guard let walk = fts_open(&arguments, options, nil) else { return [] }
        defer { fts_close(walk) }

        var found: [String] = []
        while found.count < limit, let item = fts_read(walk) {
            // A folder comes round again once its contents are done.
            guard item.pointee.fts_level > 0, Int32(item.pointee.fts_info) != FTS_DP,
                  let info = item.pointee.fts_statp
            else {
                continue
            }
            let flags = BSDFileFlags(rawValue: info.pointee.st_flags)
            if flags.blocksModification { found.append(String(cString: item.pointee.fts_path)) }
            if flags.contains(.dataless) { fts_set(walk, item, FTS_SKIP) }
        }
        return found
    }

    static func isOnLocalVolume(_ path: String) -> Bool {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return false }
        return info.f_flags & UInt32(MNT_LOCAL) != 0
    }

    /// The flags word of the item at `path` itself (a symlink's own, not its target's), or `nil`
    /// when it cannot be read, as for the file a create was about to make.
    static func flags(at path: String) -> BSDFileFlags? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return BSDFileFlags(rawValue: info.st_flags)
    }
}
