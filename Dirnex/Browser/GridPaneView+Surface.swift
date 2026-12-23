import AppKit
import DirnexCore

/// Who fills in the grid's tiles, and answers what the list's data source answers for its rows. A row is
/// redrawn through it in place, since asking the collection view for the item again would take the tile
/// down and put up another.
@MainActor
protocol GridPaneDataSource: NSCollectionViewDataSource {
    /// Make `tile` say what `row` is.
    func fill(_ tile: FileTileView, forRow row: Int)
    /// The name being typed for `row` and who hears about it, or `nil` for a row nobody is renaming.
    func nameBeingEdited(atRow row: Int) -> (name: String, delegate: any NSTextFieldDelegate)?
    /// What `row` carries when it is dragged alone, or `nil` for one that cannot be.
    func dragWriter(forRow row: Int) -> (any NSPasteboardWriting)?
    /// What a drop on `row`'s tile, or between the tiles for `nil`, would do. `nil` when it may not land.
    func dropPlan(_ info: any NSDraggingInfo, onRow row: Int?) -> PanelViewController.DropPlan?
    func performDrop(_ plan: PanelViewController.DropPlan)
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

    /// The cursor goes too, as it does with the list's selection: every caller places it again. So does
    /// a name being typed, which is given to its file, as when the list is reloaded.
    func reloadRows() {
        closeNameField()
        dropCursor()
        reloadData()
    }

    func reloadRow(_ row: Int) {
        guard row >= 0, row < rowCount else { return }
        if let tile = tile(atRow: row) {
            (dataSource as? any GridPaneDataSource)?.fill(tile, forRow: row)
        }
        updateNameField(forRow: row)
    }

    var visibleRows: Range<Int> {
        let rows = geometry.rows(touching: visibleRect)
        guard let first = rows.first, let last = rows.last else { return 0..<0 }
        return first..<(last + 1)
    }

    func rect(ofRow row: Int) -> NSRect {
        geometry.frame(ofRow: row)
    }

    /// The picture as it is drawn, or the tile for a row with no view.
    func previewFrame(ofRow row: Int) -> NSRect {
        guard let tile = tile(atRow: row) else { return rect(ofRow: row) }
        return convert(tile.pictureFrame, from: tile)
    }

    var iconSize: CGFloat { GridMetrics.pictureSide }

    func iconView(atRow row: Int) -> NSImageView? {
        tile(atRow: row)?.pictureView
    }

    func nameField(atRow row: Int, makeIfNecessary: Bool) -> NSTextField? {
        if let nameEditing, nameEditing.row == row { return nameEditing.field }
        if makeIfNecessary, tile(atRow: row) == nil { scrollRowToVisible(row) }
        return tile(atRow: row)?.nameLabel
    }
}
