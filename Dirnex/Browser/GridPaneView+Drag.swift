import AppKit

/// A drag that starts on a tile. What it carries is the pane's (`PanelViewController+Drag`), as from a row.
extension GridPaneView {
    /// Drag `row`'s tile, or every marked file when it is one of them, with the picture of the tile
    /// grabbed. Nothing happens for `..`, which carries nothing.
    func beginDrag(ofRow row: Int, from event: NSEvent) {
        let pane = dataSource as? any GridPaneDataSource
        let writers = inputDelegate?.paneSurface(self, dragWritersFromRow: row)
            ?? pane?.dragWriter(forRow: row).map { [$0] } ?? []
        guard let first = writers.first, let tile = tile(atRow: row) else { return }
        let grabbed = NSDraggingItem(pasteboardWriter: first)
        grabbed.draggingFrame = rect(ofRow: row)
        let picture = tile.dragPicture()
        grabbed.imageComponentsProvider = { [picture] }
        let items = Self.draggingItems(for: writers, replacing: grabbed)
        guard let session = startDrag(items, event) else { return }
        inputDelegate?.paneSurface(self, didBegin: session, fromRow: row)
    }
}

/// The source of a drag that starts on a tile. An object of its own, because `NSCollectionView` is a
/// source already, for drags it starts itself, and has answers of its own to all of these.
final class GridDragSource: NSObject, NSDraggingSource {
    private weak var grid: GridPaneView?

    init(grid: GridPaneView) {
        self.grid = grid
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        PanelPasteboard.dragOperations(offeredTo: context)
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        guard let grid else { return }
        grid.inputDelegate?.paneSurfaceDraggingSessionMoved(grid)
    }

    func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        guard let grid else { return }
        grid.inputDelegate?.paneSurface(grid, didEndDragWith: operation)
    }
}
