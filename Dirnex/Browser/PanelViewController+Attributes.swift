import AppKit
import DirnexCore

/// Get Info (PLAN.md §M14 Slice 4) — the pane's half of the attributes panel.
///
/// One item under the cursor opens the full single-item sheet (permissions, dates, the ACL, xattrs);
/// a marked set opens the multi-selection sheet, which edits the fields that make sense in bulk
/// (mode, flags, group, dates) as a per-item patch. Which one is a marks-over-cursor decision, the
/// same rule every file operation uses.
///
/// A row that is **not on this Mac** takes a third route (PLAN.md §M24 Slice 7):
/// ``RemoteAttributesController``, read-only, showing what the listing actually reported and
/// saying plainly what it did not. The decision is made per row rather than per pane, because a
/// results tab holds hits from anywhere and a tree draws several directories at once.
extension PanelViewController {
    @objc func showAttributes(_ sender: Any?) {
        let targets = attributesTargets()
        guard !targets.isEmpty else {
            presentNothingToShow()
            return
        }
        showAttributes(of: targets)
    }

    /// Open the panel `targets` deserve. `targets` is never empty.
    private func showAttributes(of targets: [FileEntry]) {
        guard let first = targets.first else { return }
        switch AttributesRoute.decide(for: targets) {
        case .single: showSingleAttributes(first)
        case .multiple: showMultipleAttributes(targets)
        case .remote: showRemoteAttributes(first)
        case .bulkUnavailable: presentBulkNotAvailable()
        }
    }

    // MARK: - A folder, from the background menu

    /// What Get Info describes from a right-click on the pane's empty space or its `..` row: the
    /// folder that menu is about, or `nil` where there is no folder behind it.
    ///
    /// A results tab's container is synthetic, since its hits share no folder. An archive's root is
    /// the archive itself, the file Copy Path names there too. Its table of contents answers `/`
    /// with no name and no date, so the archive file is the one thing worth describing.
    func folderInfoSubject(for directory: VFSPath) -> VFSPath? {
        if [VFSBackendID.search, .trash, .icloud].contains(directory.backend) { return nil }
        if let archivePath = directory.backend.archivePath, directory.isRoot {
            // A nested or downloaded archive is browsed from a temp copy. Describe the member or
            // server file it came from, as `archiveParent` walks back to.
            return host?.nestedArchiveRegistry.origin(ofMountAt: archivePath) ?? .local(archivePath)
        }
        return directory
    }

    /// Stat `location` and open the panel it deserves. The stat is a round trip on a server, so it
    /// runs off the main thread, and it goes through the routing backend because a `..` row or an
    /// archive's origin can be on a different backend from the pane's own listing.
    func showAttributes(ofFolder location: VFSPath) {
        let backend = backend
        Task { [weak self] in
            let result = await BlockingWork.run { () -> Result<FileEntry, any Error> in
                Result { try backend.stat(at: location) }
            }
            guard let self else { return }
            switch result {
            case let .success(entry): showAttributes(of: [entry])
            case let .failure(error): presentUnreadable(named: location.lastComponent, error: error)
            }
        }
    }

    // MARK: - A row that is not on this Mac

    /// The read-only panel M24 Slice 7 shipped, with whatever this connection will let the user
    /// change (PLAN.md §M25 Slice 5).
    ///
    /// The capability question is asked of the **backend for this row's path**, not of the pane's:
    /// a results tab holds hits from anywhere and a tree draws several connections at once, which is
    /// the per-row rule `AttributesRoute` already settled for the read half. Asking the pane instead
    /// would offer a control from the wrong account, or withhold one from the right account.
    ///
    /// Who the account is gets asked before the panel opens (PLAN.md §M38 Slice 2), so its owner and
    /// group controls are there from the first frame and a tick already made is never rebuilt away.
    /// One `ssh` the first time on a connection, off the main thread, and remembered after that.
    private func showRemoteAttributes(_ entry: FileEntry) {
        // The first answer can take a second, and a second press in it would open a second panel.
        guard !isAskingAccountIdentity else { return }
        isAskingAccountIdentity = true
        let backend = backend
        let path = entry.path
        Task { [weak self] in
            let identity = await BlockingWork.run { () -> RemoteAccountIdentity? in
                try? backend.accountIdentity(at: path, isCancelled: { false })
            }
            guard let self else { return }
            isAskingAccountIdentity = false
            presentAsMovableWindow(remoteAttributesController(for: entry, identity: identity))
        }
    }

    /// The panel over `entry`, wired to this pane and this window.
    ///
    /// Split from presenting it for the reason `remoteEditability(for:)` is: the wiring is the part
    /// worth pinning and a test that presents a real window in the test host makes the pane do real
    /// pane work and destabilizes its neighbours (docs/NOTES.md ▸ Testing). It earns the split twice
    /// over now that there are **two** hooks, because a missing one is invisible in every direction
    /// — a panel that journaled nothing would save exactly as it does today, and every remote change
    /// would silently be a one-way door again (PLAN.md §4 ▸ *Still open*, taken 2026-09-01).
    ///
    /// The same two hooks the local panel gets, and for the same reasons: journaling a commit is the
    /// window's job (⌘Z spans both panes), re-listing after one lands is this pane's.
    func remoteAttributesController(
        for entry: FileEntry,
        identity: RemoteAccountIdentity? = nil
    ) -> RemoteAttributesController {
        let controller = RemoteAttributesController(
            entry: entry,
            backend: backend,
            editability: remoteEditability(for: entry, identity: identity),
            identity: identity
        )
        controller.recordUndo = { [weak self] record in
            self?.host?.recordUndoableAction(record)
        }
        controller.onApplied = { [weak self] in self?.refreshCurrentDirectory() }
        return controller
    }

    /// What the panel over `entry` will let the user change.
    ///
    /// Split from `showRemoteAttributes` for the reason `AttributesRoute` is split from presenting a
    /// panel: this is the part worth pinning, and a test that presents a real window in the test
    /// host makes it do real pane work and destabilizes its neighbours (docs/NOTES.md ▸ Testing). It
    /// is also the one line a regression would fail silently — a pane that always answered
    /// `.readOnly` would show every remote panel exactly as M24 shipped it, with nothing to see.
    func remoteEditability(
        for entry: FileEntry,
        identity: RemoteAccountIdentity? = nil
    ) -> RemoteAttributeEditability {
        RemoteAttributeEditability.decide(
            for: entry,
            capabilities: backend.editableMetadata(at: entry.path),
            identity: identity
        )
    }

    // MARK: - Single item

    /// The row under the cursor when Get Info has a Video, Audio, Image or PDF tab for it: a file on this
    /// Mac whose bytes are here, of a name a reader knows. What Quick View's Metadata tab links to (PLAN.md
    /// §M46 ▸ Slice 12), which reads a server's file or an archive's member from a copy, and follows a link,
    /// where Get Info would describe the server's row, the member or the link itself. A `.gpr` is read for
    /// its first four bytes, as Get Info reads it (PLAN.md §M46 ▸ Slice 13).
    var quickViewDetailsEntry: FileEntry? {
        guard !cursorOnParentRow, let entry = panel.currentEntry, entry.kind == .file,
              entry.path.backend == .local, !entry.isDataless, entry.nameMatchesPath,
              FileDetailsKind.of(fileAt: URL(fileURLWithPath: entry.path.path)) != nil
        else { return nil }
        return entry
    }

    /// Get Info on the cursor's file, open on the tab with its details: the Metadata tab's link. The
    /// cursor's file whatever is marked, since that is the file Quick View is showing.
    func showDetailsAttributes() {
        guard let entry = quickViewDetailsEntry else { return }
        showSingleAttributes(entry, opensOnDetailsTab: true)
    }

    private func showSingleAttributes(_ entry: FileEntry, opensOnDetailsTab: Bool = false) {
        do {
            let snapshot = try AttributesSnapshot.read(entry)
            let controller = AttributesController(snapshot: snapshot)
            controller.opensOnDetailsTab = opensOnDetailsTab
            // Two hooks the controller needs but should not own: journaling a commit is the window's
            // job (⌘Z spans both panes), and re-listing after one lands is this pane's.
            controller.recordUndo = { [weak self] record in
                self?.host?.recordUndoableAction(record)
            }
            controller.onApplied = { [weak self] in self?.refreshCurrentDirectory() }
            controller.enqueueRecursive = { [weak self] job, sources in
                self?.enqueueRecursiveAttributes(job, sources: sources)
            }
            controller.enqueueFilmRewrite = { [weak self] job, film in
                self?.enqueueFilmRewrite(job, film: film)
            }
            controller.metadataUndoCopy = { ArchiveUndoStorage.request().undoCopy }
            presentAsMovableWindow(controller)
        } catch {
            presentUnreadable(named: entry.name, error: error)
        }
    }

    /// Hand a film rewrite Get Info's Save asked for to the window's queue (PLAN.md §M46 ▸ Slice 4).
    /// The film's folder is the job's destination, which the queue reads only for the volume.
    private func enqueueFilmRewrite(_ job: MatroskaRewriteJob, film: FileEntry) {
        host?.enqueue(
            FileOperation(
                kind: .matroskaRewrite(job),
                sources: [film],
                destinationDirectory: film.path.parent ?? panel.path
            ),
            conflictPolicy: .fail,
            resolveConflict: nil,
            onError: nil
        )
    }

    /// One spelling of the failure for both callers, so the catalog has one key and one comment.
    private func presentUnreadable(named name: String, error: any Error) {
        presentOperationFailure(
            message: String(
                localized: "Couldn’t read “\(name)”",
                comment: "Get Info failure title when the item can't be stat'ed; %@ is its name."
            ),
            detail: VFSErrorText.sentence(for: error)
        )
    }

    // MARK: - Multi-selection

    /// Read each marked item once, then open the bulk sheet. Items that can no longer be `lstat`ed
    /// (deleted between marking and opening) are dropped rather than failing the whole sheet; only if
    /// *none* survive is it an error. The ACL-presence read is what lets the panel say the mode is not
    /// the whole story for items that carry one — the same honesty the single-item sheet owes.
    private func showMultipleAttributes(_ entries: [FileEntry]) {
        let items: [MultiAttributesController.Item] = entries.compactMap { entry in
            guard let reading = try? FileAttributeIO.read(at: entry.path) else { return nil }
            let hasACL = ((try? AccessControlListIO.read(
                at: entry.path, actsOnLink: reading.isSymlink
            ))?.isEmpty == false)
            return MultiAttributesController.Item(
                entry: entry,
                attributes: reading.attributes,
                isSymlink: reading.isSymlink,
                hasAccessControlList: hasACL
            )
        }
        guard !items.isEmpty else { presentNothingToShow(); return }

        let controller = MultiAttributesController(items: items)
        controller.recordUndo = { [weak self] record in
            self?.host?.recordUndoableAction(record)
        }
        controller.onApplied = { [weak self] in self?.refreshCurrentDirectory() }
        controller.enqueueRecursive = { [weak self] job, sources in
            self?.enqueueRecursiveAttributes(job, sources: sources)
        }
        controller.enqueueMetadataBatch = { [weak self] job, files in
            self?.enqueueMetadataBatch(job, files: files)
        }
        presentAsMovableWindow(controller)
    }

    /// Hand the multi-selection sheet's batch of photos and songs to the window's queue (PLAN.md §M46 ▸
    /// Slice 8). The first file's folder is the job's destination, which the queue reads only for the
    /// volume.
    private func enqueueMetadataBatch(_ job: MetadataBatchJob, files: [FileEntry]) {
        guard let first = files.first else { return }
        host?.enqueue(
            FileOperation(
                kind: .metadataBatch(job),
                sources: files,
                destinationDirectory: first.path.parent ?? panel.path
            ),
            conflictPolicy: .fail,
            resolveConflict: nil,
            onError: nil
        )
    }

    // MARK: - Recursive apply

    /// Hand a confirmed recursive apply to the window's queue.
    ///
    /// It goes on the same queue a copy does — the volume rule, pause, cancel and determinate bar are
    /// all engine-agnostic, so a job that changes metadata instead of moving bytes needed no
    /// scheduler of its own. `destinationDirectory` is the pane's own path: nothing is written
    /// anywhere else, and the queue reads it only to work out which volume the job stresses.
    private func enqueueRecursiveAttributes(_ job: AttributeApplyJob, sources: [FileEntry]) {
        host?.enqueue(
            FileOperation(
                kind: .attributes(job),
                sources: sources,
                destinationDirectory: panel.path
            ),
            conflictPolicy: .fail,
            resolveConflict: nil,
            onError: nil
        )
        showTransientStatus(
            String(
                localized: "Changing permissions…",
                comment: "Status while a recursive attributes change is queued."
            )
        )
    }

    private func presentNothingToShow() {
        presentOperationFailure(
            message: String(
                localized: "Nothing to show info for",
                comment: "Get Info failure title when the cursor isn't on a real local item."
            ),
            detail: String(
                localized: """
                Put the cursor on a file or folder. The parent row and the app folders in the \
                merged iCloud Drive listing are the only rows Get Info cannot describe.
                """,
                comment: "Get Info failure detail; names the rows that have nothing to describe."
            )
        )
    }

    /// A marked set that is not all on this Mac.
    ///
    /// The bulk panel is an **editor** — it applies a per-item patch — and a remote row has nothing
    /// editable yet (writing is M25's). Refusing says so; the two alternatives are both quiet
    /// failures. Opening it over the local subset would edit fewer items than the user marked
    /// without mentioning it, which is what the old local-only filter did to a mixed selection; and
    /// describing the cursor row alone would ignore marks that every other gesture in the app obeys.
    private func presentBulkNotAvailable() {
        presentOperationFailure(
            message: String(
                localized: "Get Info describes one item at a time here",
                comment: "Get Info failure title for a multi-selection that is not all local."
            ),
            detail: String(
                localized: """
                The multiple-item panel edits permissions, flags and dates, and an item that is \
                not on this Mac cannot be edited yet. Clear the selection to see one item on its own.
                """,
                comment: "Get Info failure detail for a non-local multi-selection."
            )
        )
    }

    // MARK: - Targets

    /// The items Get Info describes: the marked set when anything is marked (Total Commander operates
    /// on marks over the cursor), otherwise the single cursor entry. The synthetic `..` row is never a
    /// target.
    ///
    /// **Any** row Get Info can describe, local or not (PLAN.md §M24 Slice 7).
    ///
    /// This filtered to `backend == .local` until M24 Slice 7, on the reasoning that a mode, a flags
    /// word and an ACL are things a real inode has. The first half of that is wrong — `sftp` and
    /// FTP's Unix `LIST` print a real mode, and an archive stores one — and the second is a reason
    /// to show *less* about a remote row, not nothing about it. What replaced it is a routing
    /// decision made per row rather than a filter, so a search hit and a row inside an expanded
    /// folder are judged on where **they** live rather than on what container drew them.
    ///
    /// The one row still excluded is the one whose name is not its path's: ``ICloudDrive`` puts an
    /// **app's** name over its `Documents` folder, so a panel opened on it would describe a folder
    /// under a name that is not the folder's. That is ``FileEntry/nameMatchesPath``, which is the
    /// honest form of the `!isVirtualDirectory` gate this used to carry — that one refused every
    /// ordinary file standing beside those rows, and every hit in a results tab, for the sake of a
    /// handful of synthetic ones.
    func attributesTargets() -> [FileEntry] {
        let candidates: [FileEntry]
        if panel.selectionCount > 0 {
            candidates = panel.selectedEntries
        } else if !cursorOnParentRow, let entry = panel.currentEntry {
            candidates = [entry]
        } else {
            candidates = []
        }
        return candidates.filter(\.nameMatchesPath)
    }

    /// Whether Get Info should be enabled.
    var canShowAttributes: Bool { !attributesTargets().isEmpty }
}
