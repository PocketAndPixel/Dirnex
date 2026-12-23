import AppKit

/// Another size of tile (PLAN.md §M47 Slice 6): ⌘+, ⌘− and ⌘0 (`TileZoom`), and Settings ▸ Panels.
extension GridPaneView {
    /// Lay the tiles out again and fill in those that stay on screen, whose pictures were asked for at
    /// the old size. Nothing is reloaded, so the cursor stays, and so does a name open for typing.
    ///
    /// A grid that is not on screen is laid out once it is, by then with other rows perhaps.
    func tileSizeChanged() {
        collectionViewLayout?.invalidateLayout()
        guard window != nil else { return }
        // Where it was begun is another tile now.
        endRectangle(.ended)
        layoutSubtreeIfNeeded()
        for row in visibleRows { reloadRow(row) }
    }
}
