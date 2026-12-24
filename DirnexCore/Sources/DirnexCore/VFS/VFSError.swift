import Foundation

/// Errors a backend raises, normalized across backends so the UI can react without
/// knowing which backend produced them.
public enum VFSError: Error, Sendable, Equatable {
    case notFound(VFSPath)
    case notADirectory(VFSPath)
    /// A refusal. `refusedBy` says whether the item's own permissions did it, which decides whether
    /// Full Disk Access is worth naming; only a local `EACCES` sets it (``PermissionRefusal``).
    case permissionDenied(VFSPath, refusedBy: PermissionRefusal = .unattributed)
    /// The target already exists — a directory create or a move/rename onto an
    /// occupied path (the conflict engine in M2 decides what to do about it).
    case alreadyExists(VFSPath)
    /// Any other POSIX/backend failure, carrying the raw errno for diagnostics.
    case io(path: VFSPath, code: Int32)
    /// The backend cannot do this, for a reason the user is shown. The payload is a named
    /// ``VFSUnsupportedReason`` rather than a `String` so the sentence can be translated — it
    /// reaches the screen through `VFSErrorText.sentence(for:)`, where a bare literal would be
    /// invisible to string extraction (PLAN.md §M12 Slice 11).
    case unsupported(VFSUnsupportedReason)

    /// The item the failure is about, where it names one.
    public var path: VFSPath? {
        switch self {
        case let .notFound(path), let .notADirectory(path), let .permissionDenied(path, _),
             let .alreadyExists(path), let .io(path, _): path
        case .unsupported: nil
        }
    }

    /// Whether this says the place itself is no longer there — nothing at the path, or a file where
    /// a folder was — rather than that it could not be reached this time. ⌘[ steps past a folder
    /// like that and forgets it (``NavigationHistory/dropUnreachableTarget()``); a refusal or a
    /// server that did not answer is reported and kept, because it may list next time.
    public var meansPlaceIsGone: Bool {
        switch self {
        case .notFound, .notADirectory: true
        default: false
        }
    }

    /// Map a POSIX `errno` to the closest semantic case.
    static func fromErrno(_ code: Int32, path: VFSPath) -> VFSError {
        switch code {
        case ENOENT: .notFound(path)
        case ENOTDIR: .notADirectory(path)
        case EACCES: .permissionDenied(path, refusedBy: .itemPermissions)
        case EPERM: .permissionDenied(path, refusedBy: .notPermitted(at: [path]))
        case EEXIST, ENOTEMPTY: .alreadyExists(path)
        default: .io(path: path, code: code)
        }
    }
}
