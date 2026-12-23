import AppKit
import DirnexCore

/// The marks a rectangle drawn between the rows makes (PLAN.md §M47 Slice 5). Only the grid has space to
/// draw one in, and nothing here knows that.
///
/// It adds to the marks there were, as a ⇧-click does, and with ⌘ held it flips those of what it covers,
/// as a ⌘-click does. The cursor stays. However many files it passes over, it is one step to undo.
extension PanelViewController {
    /// What the marks were before the rectangle, and what it covers now.
    struct RectangleMarks {
        let directory: VFSPath
        let before: Set<VFSPath>
        let flipping: Bool
        var rows = IndexSet()
    }

    func paneSurface(_ surface: any PaneSurface, marking rectangle: MarkingRectangle) {
        switch rectangle {
        case let .began(flipping):
            rectangleMarks = RectangleMarks(
                directory: panel.path, before: panel.selection, flipping: flipping
            )
        case let .covers(rows):
            markRectangle(covering: rows)
        case .ended:
            // Once more, for a listing that changed under it since it last moved.
            markRectangle(covering: rectangleMarks?.rows ?? [])
            finishRectangle()
        case .cancelled:
            markRectangle(covering: [])
            finishRectangle()
        }
    }

    private func markRectangle(covering rows: IndexSet) {
        // The pane can be taken somewhere else with the button still down.
        guard let marks = rectangleMarks, marks.directory == panel.path else { return }
        rectangleMarks?.rows = rows
        panel.markSweep(
            over: IndexSet(rows.compactMap { entryIndex(forRow: $0) }),
            base: marks.before,
            flipping: marks.flipping
        )
        // Every row whose mark may have changed. One with no view costs nothing.
        for row in rows.union(marks.rows) { redrawRow(row) }
        updateStatusLine()
    }

    private func finishRectangle() {
        guard let marks = rectangleMarks else { return }
        rectangleMarks = nil
        guard marks.directory == panel.path else { return }
        // Without the files that have gone since it began.
        panel.setSelection(panel.selection)
        recordMarkChange(since: marks.before, label: .mark)
        resetMouseSelectionAnchor()
        updateChrome()
        refreshQuickLookIfVisible()
    }
}
