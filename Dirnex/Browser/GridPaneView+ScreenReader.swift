import AppKit

/// What a screen reader is told about the tiles, and what its questions would leave on screen.
extension GridPaneView {
    /// The cursor, which the list reports as its selected row.
    override func accessibilitySelectedChildren() -> [Any]? {
        tile(atRow: cursorRow).map { [$0] } ?? []
    }

    /// A pane's own tiles are all made while it is laid out. AppKit makes the others, to answer VoiceOver
    /// about a file that is off screen, and never places or takes back what it gets. A recycled tile is
    /// still in this view, only hidden, and being handed out shows it. So it stayed on screen, over every
    /// folder and tab after that (measured 2026-12-23).
    override func makeItem(
        withIdentifier identifier: NSUserInterfaceItemIdentifier,
        for indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = super.makeItem(withIdentifier: identifier, for: indexPath)
        if !isLayingOut {
            itemsMadeToAnswer.append(item)
            needsLayout = true
        }
        return item
    }

    /// Before anything is drawn, as the end of a layout is. The reader keeps its item, whose view is then in
    /// no window, as it is when AppKit has no tile to recycle.
    func takeDownTilesMadeToAnswer() {
        for item in itemsMadeToAnswer where indexPath(for: item) == nil {
            item.view.removeFromSuperview()
        }
        itemsMadeToAnswer = []
    }
}
