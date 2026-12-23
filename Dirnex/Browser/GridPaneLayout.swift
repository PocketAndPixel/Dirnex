import AppKit
import DirnexCore

/// Puts the rows where the pane's geometry says: `GridGeometry`'s tiles, or `BriefGeometry`'s columns
/// (PLAN.md §M47 Slices 4 and 8).
///
/// All the arithmetic is the core's, where the keys read it too. **A flow layout in name only**, for its
/// direction: a collection view grows downwards and never sideways under any other kind, so Brief view had
/// no width to scroll (probed 2026-12-23). None of the flow layout's own places are used.
final class GridPaneLayout: NSCollectionViewFlowLayout {
    private(set) var geometry: any PaneGeometry = GridGeometry(
        rowCount: 0, width: 1, tile: GridMetrics.tile(.standard), spacing: GridMetrics.spacing
    )

    /// What the scroll view showed when `geometry` was worked out.
    private var viewport = CGSize.zero

    init(scrolling direction: NSCollectionView.ScrollDirection) {
        super.init()
        scrollDirection = direction
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The room there is, which is the scroll view's and not the view's own: that one is only brought down
    /// to a smaller pane by the size this layout answers. Its width is in whole points, since AppKit rounds the
    /// view's up to them: half a point more than a pane 420.5 wide put a scroll bar under columns that all
    /// fitted.
    static func viewport(for collectionView: NSCollectionView) -> CGSize {
        let room = collectionView.enclosingScrollView?.contentView.bounds.size
            ?? collectionView.bounds.size
        return CGSize(width: room.width.rounded(.down), height: room.height)
    }

    override func prepare() {
        super.prepare()
        guard let grid = collectionView as? GridPaneView else { return }
        let old = geometry
        geometry = grid.geometry
        viewport = Self.viewport(for: grid)
        if geometry.rowsPerLine != old.rowsPerLine || geometry.tile != old.tile {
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

    /// Scrolling changes the bounds' origin and no tile's place, so only another size asks again. The
    /// height says nothing to a grid that scrolls down.
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        guard let collectionView else { return false }
        let now = Self.viewport(for: collectionView)
        return now.width != viewport.width
            || (scrollDirection == .horizontal && now.height != viewport.height)
    }

    private func attributes(forRow row: Int) -> NSCollectionViewLayoutAttributes {
        let attributes = NSCollectionViewLayoutAttributes(
            forItemWith: IndexPath(item: row, section: 0)
        )
        attributes.frame = geometry.frame(ofRow: row)
        return attributes
    }
}
