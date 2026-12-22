import AppKit
import DirnexCore

/// Who fills in the grid's tiles. A row is redrawn through it in place, since asking the collection view
/// for the item again would take the tile down and put up another.
@MainActor
protocol GridPaneDataSource: NSCollectionViewDataSource {
    /// Make `tile` say what `row` is.
    func fill(_ tile: FileTileView, forRow row: Int)
}

/// The grid's answers to what a pane asks of the view drawing its rows.
extension GridPaneView: PaneSurface {
    var rowCount: Int { numberOfSections == 0 ? 0 : numberOfItems(inSection: 0) }

    func placeCursor(onRow row: Int?) {
        setCursorRow(row ?? -1)
    }

    /// Laid out first: after a reload the view is still as tall as the last folder made it, and the
    /// scroll would stop there (measured 2026-12-22: 84 points down instead of far down).
    func scrollRowToVisible(_ row: Int) {
        guard row >= 0, row < rowCount else { return }
        layoutSubtreeIfNeeded()
        scrollToVisible(geometry.frame(ofRow: row).insetBy(dx: 0, dy: -GridMetrics.spacing / 2))
    }

    var pageStep: Int { geometry.pageStep(height: visibleRect.height) }

    /// The cursor goes too, as it does with the list's selection: every caller places it again.
    func reloadRows() {
        dropCursor()
        reloadData()
    }

    func reloadRow(_ row: Int) {
        guard let tile = tile(atRow: row) else { return }
        (dataSource as? any GridPaneDataSource)?.fill(tile, forRow: row)
    }

    var visibleRows: Range<Int> {
        let rows = geometry.rows(touching: visibleRect)
        guard let first = rows.first, let last = rows.last else { return 0..<0 }
        return first..<(last + 1)
    }

    func rect(ofRow row: Int) -> NSRect {
        geometry.frame(ofRow: row)
    }

    var iconSize: CGFloat { GridMetrics.pictureSide }

    func iconView(atRow row: Int) -> NSImageView? {
        tile(atRow: row)?.pictureView
    }

    func nameField(atRow row: Int, makeIfNecessary: Bool) -> NSTextField? {
        if makeIfNecessary, tile(atRow: row) == nil { scrollRowToVisible(row) }
        return tile(atRow: row)?.nameLabel
    }
}
