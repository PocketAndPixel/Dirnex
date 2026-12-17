import AppKit
import DirnexCore

/// Save, when the Image tab changed a JPEG or a HEIC (PLAN.md §M46 ▸ Slice 5).
///
/// **The photo first, then the attributes**, as a film's: the photo's write moves the modification date,
/// as any write does (Oleg, 2026-12-16), and a Modified date the panel set goes over it. The photo's
/// undo step goes last in the one record, since a record's steps run in order and the photo's undo looks
/// for the date its write left. A photo is megabytes, so it is written whole, at once, into the same
/// file; there is no question to ask and no job to queue.
///
/// The core writes the bytes and ImageIO reads them back here (``PhotoRead/details(at:)``), so a save
/// lands only where the tab will read it as asked.
extension AttributesController {
    /// Writes the photo's edit off the main thread, then goes on to the attributes; keeps the sheet up
    /// on a failure.
    func savePhoto(_ editor: PhotoMetadataEditor, sender: Any?) {
        saveButton?.isEnabled = false
        let edited = editor.working
        let path = editor.path
        let witness = editor.witness
        let undoCopy = metadataUndoCopy
        Task { [weak self] in
            let outcome = await BlockingWork.run {
                PhotoMetadataSave.save(
                    edited,
                    toFileAt: path,
                    expecting: witness,
                    undoCopy: undoCopy?(),
                    reader: { PhotoRead.details(at: URL(fileURLWithPath: $0)) }
                )
            }
            guard let self else { return }
            switch outcome {
            case .success(.unchanged):
                commitAttributes(sender, metadata: nil)
            case let .success(.saved(undo)):
                commitAttributes(sender, metadata: .written(undo))
            case let .failure(failure):
                presentPhotoFailure(failure)
            }
        }
    }

    func presentPhotoFailure(_ failure: PhotoMetadataSave.Failure) {
        refreshSaveEnabled()
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = FilmSaveText.title(name: snapshot.entry.name)
        alert.informativeText = PhotoSaveText.sentence(for: failure, name: snapshot.entry.name)
        alert.addButton(withTitle: String(localized: "OK", comment: "Dismiss button."))
        alert.enableEscapeToCancel()
        if case .failed = failure { alert.offerFullDiskAccessSettings() }
        present(alert)
    }
}
