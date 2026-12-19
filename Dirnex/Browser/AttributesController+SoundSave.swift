import AppKit
import DirnexCore

/// Save, when the Audio tab changed a FLAC, MP3 or M4A song's tags (PLAN.md §M46 ▸ Slice 6), its cover
/// (Slice 10) or its other tags (Slice 14), all in one write.
///
/// **The song first, then the attributes**, as a film's and a photo's: the song's write moves the
/// modification date, as any write does (Oleg, 2026-12-16), and a Modified date the panel set goes over
/// it. The song's undo step goes last in the one record, since a record's steps run in order and the
/// song's undo looks for the date its write left.
///
/// The core writes the edit into the tag's room where it fits, and the whole file where it does not, and
/// reads it back before it counts (`SoundMetadataSave`). A song is megabytes, so it is written at once,
/// into the same file; there is no question to ask and no job to queue.
extension AttributesController {
    /// Writes the song's edit off the main thread, then goes on to the attributes; keeps the sheet up on
    /// a failure.
    func saveSound(_ editor: SoundMetadataEditor, sender: Any?) {
        saveButton?.isEnabled = false
        let edited = editor.working
        let cover = editor.cover?.edit
        let other = editor.otherTags?.tags
        let path = editor.path
        let witness = editor.witness
        let undoCopy = metadataUndoCopy
        Task { [weak self] in
            let outcome = await BlockingWork.run {
                SoundMetadataSave.save(
                    edited,
                    cover: cover,
                    other: other,
                    toFileAt: path,
                    expecting: witness,
                    undoCopy: undoCopy?()
                )
            }
            guard let self else { return }
            switch outcome {
            case .success(.unchanged):
                commitAttributes(sender, metadata: nil)
            case let .success(.saved(undo)):
                commitAttributes(sender, metadata: .written(undo))
            case let .failure(failure):
                presentSoundFailure(failure)
            }
        }
    }

    func presentSoundFailure(_ failure: SoundMetadataSave.Failure) {
        refreshSaveEnabled()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = FilmSaveText.title(name: snapshot.entry.name)
        alert.informativeText = SoundSaveText.sentence(for: failure, name: snapshot.entry.name)
        alert.addButton(withTitle: String(localized: "OK", comment: "Dismiss button."))
        alert.enableEscapeToCancel()
        if case .failed = failure { alert.offerFullDiskAccessSettings() }
        present(alert)
    }
}
