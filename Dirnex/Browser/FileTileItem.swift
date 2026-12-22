import AppKit

/// What the collection view recycles: one `FileTileView`, and the name an accessibility reader gives it.
final class FileTileItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("fileTile")

    let tile = FileTileView(frame: NSRect(origin: .zero, size: GridMetrics.tile))

    override func loadView() {
        view = tile
    }
}
