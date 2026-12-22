import AppKit
import DirnexCore

/// Inline rename (F2) — an "instant" operation like New Folder, editing the name in
/// place in the table rather than moving bytes, so it needs no progress queue (PLAN.md
/// §M2 "inline rename (F2/Enter-on-name)"). Total Commander semantics: rename acts on
/// the single cursor entry (a marked *set* is the multi-rename tool's job, M4), never
/// the synthetic `..` row.
///
/// The edit is a real editable `NSTextField` swapped into the name cell (see
/// `FileCellView.beginNameEditing`); this file drives its lifecycle and performs the
/// rename through `DirnexCore`'s `moveItem` primitive off the main thread — or, inside a writable
/// archive, by rewriting the container (`ArchiveWriter.rename`).

/// How the row under the cursor would be renamed, and so which of the two mechanisms F2 uses.
/// See `PanelViewController.renameRoute(for:)`.
enum RenameRoute: Equatable {
    /// The backend renames in place: one `moveItem` in the row's own directory.
    case backend
    /// The row is a member of a writable archive, renamed by rewriting the container at this path.
    case archiveMember(archiveOnDiskPath: String)
    /// Nothing here can be renamed — a read-only location, a trash (where a rename orphans the
    /// Put Back record), an S3 account's buckets, or a **nested** archive, whose own bytes are an
    /// extracted temp copy so a rewrite would land somewhere thrown away.
    case unavailable
}

extension PanelViewController {
    // MARK: - Menu action (dispatched to the focused pane via the responder chain)

    @objc func renameSelection(_ sender: Any?) {
        beginRename()
    }

    // MARK: - Force Click

    /// A Force Click renames the row, as one on a file's name does in Finder. The click it grew out
    /// of has already put the cursor on the row, so from here it is F2: the same `beginRename`,
    /// silent wherever F2 is (`..`, a read-only location, a trash).
    func paneSurface(_ surface: any PaneSurface, didForceClickRow row: Int) {
        // F2 renames the cursor row, so that has to be the row pressed. They differ only if the click
        // did not select it, and the field would then open on some other file.
        guard surface.cursorRow == row else { return }
        beginRename()
    }

    /// How `path` would be renamed, or `.unavailable`.
    ///
    /// `nil` — the `..` row, or an empty pane — asks about the *location* rather than about a row,
    /// which is what lets the menu validators add their own "is there something to act on" half
    /// rather than duplicating it here.
    ///
    /// **An archive member is answered before the capability**, because a browsed archive is
    /// read-only *through the VFS primitives* by design: its writes go through the app's own
    /// rewrite path, gated by `isWritableArchiveMember` rather than by the caps
    /// (`CompositeBackend.capabilities(for:)` says so in as many words). Asked of the **row** and
    /// not of the pane, so a search hit inside a `.zip` renames exactly as a browsed row does — the
    /// distinction four other properties in this app had to be corrected for (PLAN.md §M22 Slice 5).
    ///
    /// **⇧F2 reads this too, for its first target** (`multiRenameRoute(for:)`, 2026-11-05). Until
    /// then it stayed on `canRenameHere` and gray inside an archive, because its apply loop renamed
    /// each target with `backend.moveItem`, which an archive refuses; a marked set inside one
    /// archive now goes to the container as a single rewrite instead.
    func renameRoute(for path: VFSPath?) -> RenameRoute {
        if let archiveOnDiskPath = path?.backend.archivePath {
            return archiveAcceptsWrites(atOnDiskPath: archiveOnDiskPath)
                ? .archiveMember(archiveOnDiskPath: archiveOnDiskPath)
                : .unavailable
        }
        // The directory whose backend decides is the **row's own**, not the pane's. In a tree they
        // are different directories and can be different backends: an S3 account pane's own rows are
        // buckets, which nothing renames, so asking the pane refused F2 three levels inside an
        // expanded bucket (reported 2026-08-22). A synthesized container — `search:`, `icloud:` —
        // has no capabilities to speak of, and its rows are ordinary files in ordinary directories.
        let directory = path?.parent ?? panel.path
        return backend.capabilities(for: directory).contains(.rename) ? .backend : .unavailable
    }

    /// The row F2 would act on: `nil` on the `..` row, which stands for the pane's own parent rather
    /// than for anything renameable.
    var renameRow: VFSPath? {
        cursorOnParentRow ? nil : panel.currentEntry?.path
    }

    // MARK: - Begin

    /// Start editing the cursor entry's name in place. No-op when already renaming, when
    /// the cursor is on `..`/empty, or when this pane can't rename.
    func beginRename() {
        guard renamingEntryID == nil else { return }
        // The cursor is read three times below — for the gate's *directory*, for the entry, and for
        // the row — and the table's selection is the live one until its change notification fires a
        // runloop pass later. In a tree a stale cursor is a different **directory**, hence a
        // different backend, not merely a different row (docs/NOTES.md ▸ `creationDirectory`).
        reconcileCursorFromTable()
        // `canRenameCursorRow` — the same property File ▸ Rename… grays itself off, rather than a
        // second spelling of it. The two had drifted, and a menu item's own key equivalent is
        // dispatched through the item, so a mismatch is a key that works where the menu says it
        // cannot (or the reverse, which is worse: an enabled item over a flow that returns here in
        // silence).
        guard canRenameCursorRow else { return }
        guard !cursorOnParentRow, let entry = panel.currentEntry else { return }
        // Before the field opens, not after it is committed: a member of an archive whose names did
        // not decode has no sensible name to edit *from*, and the rewrite would refuse anyway —
        // discarding whatever was typed in the meantime (reported 2026-09-10). The chooser answers
        // the question, the pane comes back readable, and F2 then does the ordinary thing.
        // The chooser puts the cursor back on this member under its decoded name and calls back,
        // so F2 reads as one gesture that asked a question in the middle rather than as a key that
        // did something else. Re-entering `beginRename` rather than opening the field here is what
        // keeps one definition of what F2 does: by then the archive is declared, so this very guard
        // answers `false` and the ordinary path runs.
        if case let .archiveMember(archiveOnDiskPath) = renameRoute(for: entry.path),
           offerNameEncodingBeforeTyping(forArchiveAt: archiveOnDiskPath, thenResume: { [weak self] _ in
               self?.beginRename()
           }) {
            return
        }
        let row = row(forEntryIndex: panel.cursor)
        renamingEntryID = entry.path
        renameWasCancelled = false

        // Rebuild just this row so its name cell comes back as an editable field, then
        // hand it first-responder to open the field editor. `beginNameEditing` ran during
        // the reload because `renamingEntryID` now matches this entry.
        surface.reloadRow(row)
        surface.scrollRowToVisible(row)
        // A tile's name does not open for editing yet (PLAN.md §M47 Slice 5). Left set, the name being
        // edited would hold back every refresh of the pane for good.
        guard let field = surface.nameField(atRow: row, makeIfNecessary: true), field.isEditable else {
            renamingEntryID = nil
            return
        }
        view.window?.makeFirstResponder(field)
        selectBaseName(in: field, isDirectory: entry.isDirectoryLike)
    }

    /// Preselect the base name, so typing replaces the name but keeps a file's extension; a folder
    /// is selected whole (`RenameSelection` has the rule). Done here, right after the field takes
    /// first responder (which selects all by default), rather than in
    /// `controlTextDidBeginEditing`: that notification fires on the first *edit*, not on focus, so
    /// a selection set there would land a keystroke too late.
    private func selectBaseName(in field: NSTextField, isDirectory: Bool) {
        guard let editor = field.currentEditor() else { return }
        editor.selectedRange = RenameSelection.range(
            forName: field.stringValue,
            isDirectory: isDirectory
        )
    }

    // MARK: - Commit

    /// Rename `source` (currently named `oldName`, in the pane's directory) to `newName`.
    /// The cursor lands on the renamed entry by its new identity after the re-list.
    ///
    /// Internal, not private: `PathRenameTests` drives the commit through it, since the field editor
    /// that calls it needs a person.
    func performRename(source: VFSPath, oldName: String, to rawName: String) {
        let newName = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        // The field opened on the name as the row draws it, so a name holding a control character
        // (`Icon\r`) comes back as its picture (`Icon␍`) when nothing was typed. That is an
        // unchanged name too: compared with the real one alone, Return renamed the file to its own
        // picture.
        let shownName = FileNameDisplay.visible(oldName)
        // An empty or unchanged name is a silent cancel.
        guard !newName.isEmpty, newName != oldName, newName != shownName else {
            focusTable()
            return
        }
        // A `/` makes the name a path below the item's own folder: a move, with the folders on the
        // way made (2026-11-18, `+RenameIntoPath`). It used to be refused.
        guard !newName.contains("/") else {
            performPathRename(source: source, shownName: shownName, typed: newName)
            return
        }

        // The third reader of the route, and the one whose omission is this family's own recorded
        // failure: a decision extracted for a key and a validator, with the *act* below still
        // calling the local-only verb (docs/NOTES.md ▸ Design lessons, the ninth axis).
        switch renameRoute(for: source) {
        case let .archiveMember(archiveOnDiskPath):
            renameArchiveMember(
                source, to: newName, oldName: oldName, inArchiveAt: archiveOnDiskPath
            )
            return
        case .unavailable:
            // Reachable only if the location stopped accepting renames between the key press and
            // the commit — the pane navigated away under an open field editor. Silent, because the
            // gesture was already answered by the field closing.
            focusTable()
            return
        case .backend:
            break
        }

        // The new name lands in the entry's *own* directory, not the pane's. In tree mode the
        // cursor can sit on a row inside an expanded child folder, so `panel.path` (the tree root)
        // is not where `source` lives — rebuilding the destination from it renamed the file *and*
        // moved it up to the root (docs/NOTES.md ▸ the second-index-space trap). `source.parent` is
        // where it actually is; it is `nil` only at the backend root, which is never an entry.
        let destination = (source.parent ?? panel.path).appending(newName)
        // `rename(2)` silently *overwrites* an existing file, so — unlike New Folder, which
        // `mkdir` protects with EEXIST — we must refuse a colliding name ourselves. A
        // case-only change ("foo" → "Foo") is allowed: on case-insensitive APFS the
        // destination "exists" but is the same inode, and `rename` performs the case fix.
        let caseOnlyChange = newName.lowercased() == oldName.lowercased()
        // The entry as the pane already knows it, captured before the attempt: a backend that
        // cannot rename in place (an S3 prefix — `EXDEV`) hands the work to the queue, which needs
        // a `FileEntry`, and re-`stat`ing to get one would be a second billed round trip.
        let sourceEntry = panel.displayedIndex(ofID: source).flatMap { panel.displayedEntry(at: $0) }
        let backend = backend
        Task {
            do {
                try await BlockingWork.run {
                    Result {
                        if !caseOnlyChange, (try? backend.stat(at: destination)) != nil {
                            throw VFSError.alreadyExists(destination)
                        }
                        try backend.moveItem(at: source, to: destination)
                    }
                }.get()
                // A search snapshot cannot re-list itself, so its rows are put where the rename left
                // them by hand, hits inside a renamed folder included; every other listing re-lists
                // or re-gathers below.
                noteSearchHitsRenamed(
                    [SearchSnapshot.Renamed(from: source, to: destination)], landing: destination
                )
                refreshCurrentDirectory(selecting: destination)
                focusTable()
                host?.recordUndoableAction(.rename(from: source, to: destination))
            } catch {
                // `EXDEV` is the backend asking for the long way round, not a failure: run it as a
                // job (PLAN.md §M21). Without the entry there is nothing to enqueue, so it falls
                // through to the ordinary alert rather than reporting a success nobody performed.
                if RenameDeferral.isDeferred(error), let sourceEntry {
                    focusTable()
                    queueDeferredRenames([DeferredRename(source: sourceEntry, newName: newName)])
                    return
                }
                presentOperationFailure(
                    message: String(
                        localized: "Can’t rename “\(shownName)”",
                        comment: "Rename failure title; %@ is the current name."
                    ),
                    detail: describe(error)
                )
                focusTable()
            }
        }
    }
}

// MARK: - NSTextFieldDelegate (edit lifecycle for the inline name field)

extension PanelViewController: NSTextFieldDelegate {
    /// Esc aborts the rename. Ending first-responder here fires `controlTextDidEndEditing`,
    /// which sees `renameWasCancelled` and reverts instead of committing.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            renameWasCancelled = true
            view.window?.makeFirstResponder(surface)
            return true
        }
        return false
    }

    /// Editing ended — via Return (commit), Esc (cancel, flagged above), or focus loss
    /// (commit). Revert the cell to a label and, unless canceled, perform the rename.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let entryID = renamingEntryID,
              let field = notification.object as? NSTextField else { return }
        let newName = field.stringValue
        let canceled = renameWasCancelled
        // A live refresh (FSEvents / directory-size total) that arrived mid-edit was deferred
        // rather than allowed to tear the field editor apart; replay it now so the pane catches
        // up on the change it skipped. The commit path re-lists anyway, but the cancel/no-op
        // paths would otherwise leave the pane stale.
        let owedRefresh = renamePendingRefresh
        renamingEntryID = nil
        renameWasCancelled = false
        renamePendingRefresh = false

        // Revert the edited row back to a plain label (the commit path re-lists anyway,
        // but the cancel/no-op paths rely on this).
        let row = row(forEntryIndex: panel.cursor)
        surface.reloadRow(row)

        guard !canceled else {
            focusTable()
            if owedRefresh { catchUpAfterRename() }
            landRequestedSort()
            return
        }
        performRename(source: entryID, oldName: entryID.lastComponent, to: newName)
        if owedRefresh { catchUpAfterRename() }
        landRequestedSort()
    }

    /// Do what the open rename held back: land the tree rows that arrived under it, and refresh.
    ///
    /// The rows land a hop later, since an edit can end inside a reload of the table. The refresh then
    /// goes after them, so it re-reads their folders too: a name can stay open for minutes. Rows the pane
    /// has moved on from are nobody's (`resumeDroppedTreeLoads` asks again), and so is the refresh once
    /// it has: it would abandon the load bringing in the next folder.
    private func catchUpAfterRename() {
        let token = loadToken
        let held = treeListingsHeldByRename.filter { $0.plan.token == token }
        treeListingsHeldByRename = []
        guard !held.isEmpty else {
            refreshCurrentDirectory()
            return
        }
        Task {
            for rows in held { landTreeChild(rows.listing, rows.plan) }
            if token == loadToken { refreshCurrentDirectory() }
        }
    }
}
