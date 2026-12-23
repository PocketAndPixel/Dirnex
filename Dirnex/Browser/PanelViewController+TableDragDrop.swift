import AppKit

/// The table's half of dragging: which gestures it offers, and the `NSTableViewDataSource` methods a
/// drag out and a drop in arrive through. What a dragged row carries is `PanelViewController+Drag`,
/// and what a drop does is `PanelViewController+Drop`, neither of which is about a table.
///
/// The conformance is declared in `PanelViewController+Table`.
extension PanelViewController {
    /// Configure the pane as a drag source and register it to receive file-URL drops.
    func configureDragging() {
        for context in [NSDraggingContext.outsideApplication, .withinApplication] {
            tableView.setDraggingSourceOperationMask(
                PanelPasteboard.dragOperations(offeredTo: context),
                forLocal: context == .withinApplication
            )
        }
        // Both carriers: Dirnex's own payload (which can name a row on a server) and the file URLs
        // Finder, Mail and everything else send. Ours is listed first because it is the richer one.
        tableView.registerForDraggedTypes(PanelPasteboard.acceptedDragTypes)
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        dragWriter(forRow: row)
    }

    func tableView(
        _ tableView: NSTableView,
        draggingSession session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        paneSurface(self.tableView, didEndDragWith: operation)
    }

    func tableView(
        _ tableView: NSTableView,
        validateDrop info: NSDraggingInfo,
        proposedRow row: Int,
        proposedDropOperation dropOperation: NSTableView.DropOperation
    ) -> NSDragOperation {
        guard let plan = dropPlan(info, row: row, dropOperation: dropOperation) else {
            return []
        }
        // Highlight the specific folder row for an "into this folder" drop, else the whole
        // pane (row -1, `.on`) for a drop into the current directory.
        tableView.setDropRow(plan.highlightRow ?? -1, dropOperation: .on)
        return plan.operation
    }

    func tableView(
        _ tableView: NSTableView,
        acceptDrop info: NSDraggingInfo,
        row: Int,
        dropOperation: NSTableView.DropOperation
    ) -> Bool {
        guard let plan = dropPlan(info, row: row, dropOperation: dropOperation) else {
            return false
        }
        performDrop(plan)
        return true
    }
}
