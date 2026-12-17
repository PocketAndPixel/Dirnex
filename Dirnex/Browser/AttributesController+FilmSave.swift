import AppKit
import DirnexCore

/// Save, when the Video tab changed a Matroska, WebM, MP4 or MOV film (PLAN.md §M46 ▸ Slices 4 and 7).
///
/// **The film first, then the attributes**, so a Modified date the panel set is the date the file
/// keeps: the film's write moves it, as any write does (Oleg, 2026-12-16). The panel's edits are then
/// laid over the attributes as the write left them, and the film's undo step goes last in the one
/// record, since a record's steps run in order and the film's undo checks for the date its write left.
///
/// **An edit the film's header has no room for** asks first, and is then written by the window's queue
/// as a job of its own (``MatroskaRewriteJob``): Get Info is app-modal, and over a share a film takes
/// minutes to write again. The attributes are saved at once, and the rewrite keeps the date they set.
///
/// **An MP4 or a MOV** is written at once, as a song is. Where its header has no room it moves to the
/// end of the file and leaves a `free` box behind, which writes megabytes rather than the film (Oleg,
/// 2026-12-17), so there is no question to ask and no job to queue.
extension AttributesController {
    /// What a film's, a song's or a photo's half of a Save came to, for the attributes' half to finish
    /// with.
    enum MetadataSave {
        /// Written in place; the step undoes it, `nil` where the old bytes could not be kept.
        case written(UndoStep?)
        /// No room in place, and the user said yes: the film is written again whole, after the
        /// attributes, with this metadata.
        case rewrite(MatroskaMetadata)
    }

    /// Writes the film's edit off the main thread, then goes on to the attributes; keeps the sheet up on
    /// a failure.
    func saveFilm(_ editor: FilmMetadataEditor, sender: Any?) {
        saveButton?.isEnabled = false
        switch editor.working {
        case let .matroska(edited): saveMatroska(edited, editor: editor, sender: sender)
        case let .mp4(edited): saveMP4(edited, editor: editor, sender: sender)
        }
    }

    /// A Matroska film's edit, in place; asks about a rewrite when the edit has no room.
    private func saveMatroska(_ edited: MatroskaMetadata, editor: FilmMetadataEditor, sender: Any?) {
        let path = editor.path
        let witness = editor.witness
        Task { [weak self] in
            let outcome = await BlockingWork.run {
                MatroskaMetadataSave.saveInPlace(edited, toFileAt: path, expecting: witness)
            }
            guard let self else { return }
            switch outcome {
            case .success(.unchanged), .success(.saved(undo: nil)):
                commitAttributes(sender, metadata: nil)
            case let .success(.saved(undo?)):
                commitAttributes(sender, metadata: .written(undo))
            case .success(.needsRewrite):
                askRewrite(edited, sender: sender)
            case let .failure(failure):
                presentFilmFailure(failure)
            }
        }
    }

    /// An MP4's or a MOV's edit, in place or with its header moved to the end.
    private func saveMP4(_ edited: MP4FilmMetadata, editor: FilmMetadataEditor, sender: Any?) {
        let path = editor.path
        let witness = editor.witness
        let undoCopy = metadataUndoCopy
        Task { [weak self] in
            let outcome = await BlockingWork.run {
                MP4FilmSave.save(edited, toFileAt: path, expecting: witness, undoCopy: undoCopy?())
            }
            guard let self else { return }
            switch outcome {
            case .success(.unchanged):
                commitAttributes(sender, metadata: nil)
            case let .success(.saved(undo)):
                commitAttributes(sender, metadata: .written(undo))
            case let .failure(failure):
                let isWriteFailure = if case .failed = failure { true } else { false }
                presentFilmFailure(
                    FilmSaveText.mp4Sentence(for: failure, name: snapshot.entry.name),
                    offersFullDiskAccess: isWriteFailure
                )
            }
        }
    }

    /// The question before a film is written again whole: how much, and whether Undo can put it back.
    private func askRewrite(_ edited: MatroskaMetadata, sender: Any?) {
        let name = snapshot.entry.name
        let size = ByteCountFormatter.string(
            fromByteCount: snapshot.entry.byteSize,
            countStyle: .file
        )
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = String(
            localized: "Write “\(name)” again?",
            comment: "Get Info, before a film is rewritten whole to fit a longer title or name. %@ is its name."
        )
        alert.informativeText = ArchiveUndoStorage.willBeUndoable(
            archiveAt: snapshot.entry.path.path
        )
            ? String(
                localized: """
                The change doesn’t fit in the room the film keeps for it, so the whole film, \(size), is \
                written again in the background. Undo puts it back.
                """,
                comment: "Get Info's rewrite question when the old film can be kept for Undo. %@ is the film's size."
            )
            : String(
                localized: """
                The change doesn’t fit in the room the film keeps for it, so the whole film, \(size), is \
                written again in the background. This can’t be undone.
                """,
                comment: "Get Info's rewrite question when the film is too large to keep for Undo. %@ is its size."
            )
        alert.addButton(withTitle: String(
            localized: "Write Again",
            comment: "Get Info's rewrite question: the button that writes the whole film again."
        ))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.enableEscapeToCancel()
        let answer: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            if response == .alertFirstButtonReturn {
                commitAttributes(sender, metadata: .rewrite(edited))
            } else {
                refreshSaveEnabled()
            }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }

    /// Journals what the Save did, the film's, the song's or the photo's step last, and queues a rewrite
    /// the user said yes to. `attributeSteps` are the attributes' own undo steps; `modified` is a Modified
    /// date the panel set, for the rewrite to keep.
    func finishMetadata(_ metadata: MetadataSave?, attributeSteps: [UndoStep], modified: Date?) {
        var steps = attributeSteps
        if case let .written(step?) = metadata { steps.append(step) }
        if !steps.isEmpty {
            recordUndo?(UndoRecord(label: .changeAttributes, steps: steps))
        }
        guard case let .rewrite(edited) = metadata else { return }
        let path = snapshot.entry.path.path
        enqueueFilmRewrite?(
            MatroskaRewriteJob(
                path: path,
                edited: edited,
                witness: ArchiveUndoWitness.current(ofFileAt: path),
                modified: modified
            ),
            snapshot.entry
        )
    }

    /// Whether the film is still the one the tab read, checked before a rewrite's attributes are saved.
    func filmIsAsRead() -> Bool {
        filmEditor?.witness?.matchesFile(at: snapshot.entry.path.path) ?? true
    }

    func presentFilmFailure(_ failure: MatroskaMetadataSave.Failure) {
        let isWriteFailure = if case .failed = failure { true } else { false }
        presentFilmFailure(
            FilmSaveText.sentence(for: failure, name: snapshot.entry.name),
            offersFullDiskAccess: isWriteFailure
        )
    }

    /// The alert for a film that did not save, with `sentence` the reason; none for a Stop.
    /// `offersFullDiskAccess` for a write the system refused, which a missing grant can be.
    private func presentFilmFailure(_ sentence: String?, offersFullDiskAccess: Bool) {
        refreshSaveEnabled()
        guard let sentence else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = FilmSaveText.title(name: snapshot.entry.name)
        alert.informativeText = sentence
        alert.addButton(withTitle: String(localized: "OK", comment: "Dismiss button."))
        alert.enableEscapeToCancel()
        if offersFullDiskAccess { alert.offerFullDiskAccessSettings() }
        present(alert)
    }
}
