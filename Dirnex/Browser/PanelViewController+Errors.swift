import AppKit
import DirnexCore

/// User-facing presentation of directory-load failures for a file pane. Split out so
/// the controller proper stays focused on the panel/table plumbing; nothing here
/// touches the `Panel` model, only the view and the error.
extension PanelViewController {
    /// Report a failed listing on the pane it happened in — and *only* there.
    ///
    /// This is an alert the app raises **unasked**: `viewDidLoad` → `activateTab()` → `navigate`
    /// lists a path nobody has just clicked, so a pane with no window has nobody to tell.
    /// ``NSAlert/beginSheetIfVisible(over:completionHandler:)`` is where that rule and the
    /// measurement behind it live; the failure is still reported wherever it can be seen.
    ///
    /// `viewIfLoaded`, because reading `view` *loads* it, and loading it runs the launch listing
    /// (`isRemoteRefreshWanted` gives the same rule). A pane with no view has no window either.
    func presentLoadFailure(_ error: Error, path: VFSPath) {
        let alert = NSAlert()
        alert.messageText = String(localized: "Can’t open “\(path.displayName)”")
        alert.informativeText = describe(error)
        alert.alertStyle = .warning
        alert.addButton(withTitle: String(localized: "OK"))
        alert.enableEscapeToCancel()
        alert.offerFullDiskAccessSettings()
        alert.beginSheetIfVisible(over: viewIfLoaded?.window)
    }

    /// A human-readable sentence for an error. Internal (not private) so the file-op
    /// presenters in `PanelViewController+FileOps` can reuse the same phrasing.
    func describe(_ error: Error) -> String { VFSErrorText.sentence(for: error) }
}

/// The single source of truth for turning a `VFSError` into a user-facing sentence, shared
/// by the pane's load/op error sheets, the queue's failure summary, and the per-file error
/// dialog (`ErrorDialog`). Free of any view state so it can run on any actor.
enum VFSErrorText {
    /// The one sentence that sends the user to Full Disk Access. Named so the alerts can tell they
    /// are giving that advice and offer the way there (``NSAlert/offerFullDiskAccessSettings(closesAlert:open:)``).
    static var fullDiskAccessAdvice: String {
        String(localized: """
        You don’t have permission. Dirnex may need Full Disk Access in System Settings.
        """)
    }

    static func sentence(for error: Error) -> String {
        sentence(for: error) { NetworkVolume.root(of: $0) != nil }
    }

    /// The sentence with the network-share question handed in — the seam the tests fill, because
    /// the real answer needs a mounted share. Asked only for a local `permissionDenied`, so every
    /// other failure costs no syscall.
    static func sentence(for error: Error, isOnNetworkShare: (VFSPath) -> Bool) -> String {
        // The encrypted-archive vocabulary reaches the screen through the same `describe(_:)` calls
        // a `VFSError` does, and its `localizedDescription` is the useless synthesized one
        // ("…error 1."). Joined here, once, so no call site has to know which family it caught.
        if let archiveError = error as? EncryptedArchiveError {
            return LocalizedCatalog.sentence(for: archiveError)
        }
        guard let vfsError = error as? VFSError else { return error.localizedDescription }
        switch vfsError {
        case let .permissionDenied(path, refusal):
            // **Full Disk Access is a macOS grant, and on a server it is advice about the wrong
            // machine.** This sentence had no idea which backend it was describing, so every remote
            // refusal — an S3 bucket policy, an SFTP mode, an FTP account — sent the user to a
            // System Settings pane that cannot affect the file, and had done since those backends
            // shipped. The path carries its backend, so the split costs nothing and needs no change
            // to `VFSError` (found 2026-08-18 by an archived S3 object, PLAN.md §M21).
            // **Photos is the one place where System Settings *is* the remedy** (PLAN.md §M28). The
            // library is read through PhotoKit behind a privacy grant of its own — not Full Disk
            // Access, which cannot open it, and not a server, which is not involved — so it is named
            // ahead of the remote test the library answers.
            if path.backend.isPhotos {
                return String(localized: """
                Dirnex isn’t allowed to read your Photos library. You can allow it in System Settings \
                under Privacy & Security ▸ Photos.
                """)
            }
            if path.backend.isRemoteConnection {
                return String(localized: """
                The server refused that. This account may not have permission for it.
                """)
            }
            // **The same rule, arriving on a path that *is* on this Mac.** A sync client's mount
            // under `~/Library/CloudStorage` is an ordinary local path with an ordinary local
            // backend, so the remote test above cannot see it — and Full Disk Access does not gate
            // that tree at all (probed 2026-07-21), so the sentence below is advice about a switch
            // that is already on and could not help if it were off. Reachable today rather than in
            // theory: a Google Drive mount root is `dr-x------`, so every refusal it hands back is
            // `EACCES` → `.permissionDenied` (measured 2026-08-31, PLAN.md §M26 Slice 3).
            //
            // `~/Library/Mobile Documents` deliberately keeps the Full Disk Access sentence: it
            // *is* TCC-gated, so there the advice is right. The two provider roots are opposites
            // for this question even though they are twins for the trash route.
            if CloudStorageMounts.isInsideCloudStorage(path) {
                return String(localized: """
                The sync client refused that. This account may not have permission for it.
                """)
            }
            // **And a mounted share is the server's refusal arriving under a local path.** An SMB
            // volume is browsed by `LocalBackend`, so the remote test above cannot see it either.
            // Measured 2026-10-11: a Synology share's `#recycle` refuses its listing to the account
            // the share was mounted as, and once that refusal surfaced, the sentence below would
            // have sent the user to a switch on this Mac for a decision the NAS made. The server's own sentence is the right one word for word,
            // so it shares that catalog key and needs no new translations.
            if isOnNetworkShare(path) {
                return String(localized: """
                The server refused that. This account may not have permission for it.
                """)
            }
            // **And an `EACCES` on this Mac's own disk is the item's mode bits, which no grant
            // lifts.** Reported 2026-10-30 on another account's `drwx------` Documents: the sheet
            // sent an administrator to Full Disk Access, which TCC refusals need and this one cannot
            // use, since they arrive as `EPERM` (``PermissionRefusal``). It comes after the share
            // test because a share's `EACCES` is the server's decision, not a mode on this Mac.
            if refusal == .itemPermissions {
                return String(localized: """
                File permissions don’t allow that for this account, and Full Disk Access can’t change \
                them. The owner or an administrator can.
                """)
            }
            // **A locked item is the other `EPERM` this Mac's own disk gives**, and the same errno as
            // TCC, so the core reads the flags at the failure (``PermissionRefusal/locked(_:)``).
            // Named, because the lock may be on the folder rather than on the item in the title.
            if case let .locked(item) = refusal {
                return String(
                    localized: "“\(item.displayName)” is locked. Turn off Locked in Get Info, then try again.",
                    comment: """
                    Error sentence: an item or its folder is locked (Finder's Locked, UF_IMMUTABLE); %@ is \
                    the locked item's name. "Locked" and "Get Info" are the names Get Info uses.
                    """
                )
            }
            // **The lock can also be further down**, where the title names a folder that is not locked
            // and Get Info on it shows Locked off (reported 2026-12-24). So the folder and the item
            // are both named, the item by its way down from the folder when it is not directly inside.
            if case let .containsLocked(item, hasMore) = refusal {
                let way = item.path.dropFirst(path.path.count).drop { $0 == "/" }
                return containsLockedSentence(
                    folder: path.displayName,
                    item: String(way),
                    hasMore: hasMore
                )
            }
            return fullDiskAccessAdvice
        case .notFound:
            return String(localized: "The item no longer exists.")
        case .notADirectory:
            return String(localized: "That item isn’t a folder.")
        case .alreadyExists:
            return String(localized: "An item with that name already exists here.")
        case let .io(_, code):
            return String(localized: "The system reported an error (code \(code)).")
        case let .unsupported(reason):
            // The one case whose text the core authors. It is a named reason, not a string, so it
            // can be looked up here rather than passed through in English (PLAN.md §M12 Slice 11).
            return LocalizedCatalog.sentence(for: reason)
        }
    }

    private static func containsLockedSentence(folder: String, item: String, hasMore: Bool) -> String {
        hasMore
            ? String(
                localized: """
                “\(folder)” contains locked items, including “\(item)”. Turn off Locked for them in Get Info, \
                then try again.
                """,
                comment: """
                Error sentence: a folder can't be deleted because several items inside it are locked \
                (Finder's Locked, UF_IMMUTABLE). The first %@ is the folder's name, the second one locked \
                item's name or path inside it. "Locked" and "Get Info" are the names Get Info uses.
                """
            )
            : String(
                localized: """
                “\(folder)” contains a locked item, “\(item)”. Turn off Locked for it in Get Info, then try again.
                """,
                comment: """
                Error sentence: a folder can't be deleted because one item inside it is locked (Finder's \
                Locked, UF_IMMUTABLE). The first %@ is the folder's name, the second the locked item's \
                name or path inside it. "Locked" and "Get Info" are the names Get Info uses.
                """
            )
    }
}
