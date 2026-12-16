import AppKit
import DirnexCore

/// The end of a film rewrite Get Info's Save queued (PLAN.md §M46 ▸ Slice 4): its undo step into the
/// journal, or its failure in a film's words. The panes have re-listed by the time this runs.
extension BrowserWindowController {
    func presentMatroskaRewriteOutcome(of report: OperationReport, kind: FileOperation.Kind) {
        guard case let .matroskaRewrite(job) = kind, let result = report.matroskaRewrite else { return }
        let name = (job.path as NSString).lastPathComponent
        switch result {
        case let .success(.saved(undo?)):
            recordUndoableAction(UndoRecord(label: .changeAttributes, steps: [undo]))
        case .success:
            // Saved with no copy kept, which the question said; or, as it turned out, nothing to write.
            break
        case let .failure(failure):
            guard let sentence = FilmSaveText.sentence(for: failure, name: name) else { return }
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = FilmSaveText.title(name: name)
            alert.informativeText = sentence
            alert.addButton(withTitle: String(
                localized: "OK",
                comment: "Dismiss button on a file-operation failure alert."
            ))
            alert.enableEscapeToCancel()
            if case .failed = failure { alert.offerFullDiskAccessSettings() }
            // A job that finished minutes after it was queued — see `beginSheetIfVisible`.
            alert.beginSheetIfVisible(over: window)
        }
    }
}
