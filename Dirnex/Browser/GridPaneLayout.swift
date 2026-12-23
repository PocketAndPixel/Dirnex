import AppKit
import DirnexCore

/// Puts the grid's tiles where `GridGeometry` says (PLAN.md §M47 Slice 4).
///
/// All the arithmetic is the core's, where the keys read it too. `NSCollectionViewFlowLayout` would
/// work out columns of its own, and an arrow key would then have to be told about them.
final class GridPaneLayout: NSCollectionViewLayout {
    private(set) var geometry = GridPaneLayout.geometry(rowCount: 0, width: 1, tileSize: .standard)

    static func geometry(rowCount: Int, width: CGFloat, tileSize: GridTileSize) -> GridGeometry {
        GridGeometry(
            rowCount: rowCount,
            width: width,
            tile: GridMetrics.tile(tileSize),
            spacing: GridMetrics.spacing
        )
    }

    /// The width there is to fill, which is the scroll view's and not the view's own: that one is only
    /// brought down to a narrower pane by the size this layout answers.
    static func width(for collectionView: NSCollectionView) -> CGFloat {
        collectionView.enclosingScrollView?.contentView.bounds.width ?? collectionView.bounds.width
    }

    override func prepare() {
        super.prepare()
        guard let grid = collectionView as? GridPaneView else { return }
        let old = geometry
        geometry = grid.geometry
        if geometry.columns != old.columns || geometry.tile != old.tile {
            grid.tilesWillMove(from: old, to: geometry)
        }
    }

    override var collectionViewContentSize: NSSize { geometry.contentSize }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        geometry.rows(touching: rect).map { attributes(forRow: $0) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard (0..<geometry.rowCount).contains(indexPath.item) else { return nil }
        return attributes(forRow: indexPath.item)
    }

    /// Scrolling changes the bounds' origin and no tile's place, so only a new width asks again.
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        collectionView.map { Self.width(for: $0) != geometry.width } ?? false
    }

    private func attributes(forRow row: Int) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(
            forItemWith: IndexPath(item: row, section: 0)
        )
        attributes.frame = geometry.frame(ofRow: row)
        return attributes
    }
}
