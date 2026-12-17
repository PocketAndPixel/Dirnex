import AppKit
import DirnexCore

/// The end of a batch of photos and songs Get Info's Save queued for several items (PLAN.md §M46 ▸
/// Slice 8): one undo record for every file it changed, a stopped batch's included, and what it could not
/// change or cannot put back in a photo's or a song's words. The panes have re-listed by the time this
/// runs.
extension BrowserWindowController {
    func presentMetadataBatchOutcome(of report: OperationReport) {
        guard let outcome = report.metadataBatch else { return }
        if !outcome.undo.isEmpty {
            recordUndoableAction(UndoRecord(label: .changeAttributes, steps: outcome.undo))
        }
        guard let (title, detail) = MetadataBatchText.report(outcome) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: String(
            localized: "OK",
            comment: "Dismiss button on a file-operation failure alert."
        ))
        alert.enableEscapeToCancel()
        if outcome.failures.contains(where: MetadataBatchText.isWriteRefusal) {
            alert.offerFullDiskAccessSettings()
        }
        // A job that finished minutes after it was queued — see `beginSheetIfVisible`.
        alert.beginSheetIfVisible(over: window)
    }
}
