import AppKit
import DirnexCore

/// Save, when the Video tab changed a Matroska or WebM film (PLAN.md §M46 ▸ Slice 4).
///
/// **The film first, then the attributes**, so a Modified date the panel set is the date the file
/// keeps: the film's write moves it, as any write does (Oleg, 2026-12-16). The panel's edits are then
/// laid over the attributes as the write left them, and the film's undo step goes last in the one
/// record, since a record's steps run in order and the film's undo checks for the date its write left.
///
/// **An edit the film's header has no room for** asks first, and is then written by the window's queue
/// as a job of its own (``MatroskaRewriteJob``): Get Info is app-modal, and over a share a film takes
/// minutes to write again. The attributes are saved at once, and the rewrite keeps the date they set.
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

    /// Writes the film's edit in place off the main thread, then goes on to the attributes; asks about
    /// a rewrite when the edit has no room, and keeps the sheet up on a failure.
    func saveFilm(_ editor: FilmMetadataEditor, sender: Any?) {
        saveButton?.isEnabled = false
        let edited = editor.working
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
        refreshSaveEnabled()
        guard let sentence = FilmSaveText.sentence(for: failure, name: snapshot.entry.name) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = FilmSaveText.title(name: snapshot.entry.name)
        alert.informativeText = sentence
        alert.addButton(withTitle: String(localized: "OK", comment: "Dismiss button."))
        alert.enableEscapeToCancel()
        if case .failed = failure { alert.offerFullDiskAccessSettings() }
        present(alert)
    }
}
