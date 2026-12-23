import AppKit
import DirnexCore

/// Brief view (PLAN.md §M47 Slice 8): the same view with its rows in columns. The cursor, the keys, the
/// drags, F2 and the rectangle are the grid's, over `BriefGeometry`. What is here is what turns with it.
extension GridPaneView {
    /// Another shape, another folder's names or another height of row. The caller draws the rows again,
    /// which is also when this is asked for (`reloadRows`).
    func briefChanged(from old: BriefMetrics?) {
        endRectangle(.ended)
        guard (old == nil) != (brief == nil) else {
            collectionViewLayout?.invalidateLayout()
            return
        }
        // One shape's place on screen means nothing to the other, and each scrolls one way only.
        collectionViewLayout = GridPaneLayout(scrolling: brief == nil ? .vertical : .horizontal)
        startFromTheFirstRow()
    }

    /// Brief view's columns, or `nil` for a grid.
    var briefGeometry: BriefGeometry? {
        guard let brief else { return nil }
        let viewport = GridPaneLayout.viewport(for: self)
        return BriefGeometry(
            rowCount: rowCount, viewport: viewport,
            row: brief.row(inPaneOf: viewport.width), gap: BriefMetrics.gap
        )
    }

    // MARK: - The wheel

    /// What would scroll down is turned sideways, as Total Commander turns it: a column for each notch of a
    /// wheel, and a swipe point for point (`SidewaysScroll`). A mouse with one wheel had no way to scroll
    /// Brief view otherwise.
    override func scrollWheel(with event: NSEvent) {
        guard let geometry = briefGeometry else {
            super.scrollWheel(with: event)
            return
        }
        switch sidewaysScroll.answer(to: event) {
        case .turn: scrollSideways(by: event, in: geometry)
        case let .leave(event): super.scrollWheel(with: event)
        case .wait: enclosingScrollView?.flashScrollers()
        }
    }

    private func scrollSideways(by event: NSEvent, in geometry: BriefGeometry) {
        guard let scrollView = enclosingScrollView, event.scrollingDeltaY != 0 else { return }
        let clip = scrollView.contentView
        let now = clip.bounds.minX
        let offset = if event.hasPreciseScrollingDeltas {
            min(max(now - event.scrollingDeltaY, 0), geometry.contentSize.width - clip.bounds.width)
        } else {
            geometry.offset(from: now, scrollingBy: event.scrollingDeltaY > 0 ? -1 : 1)
        }
        guard offset != now else { return }
        clip.scroll(to: NSPoint(x: offset, y: 0))
        scrollView.reflectScrolledClipView(clip)
        scrollView.flashScrollers()
    }
}
