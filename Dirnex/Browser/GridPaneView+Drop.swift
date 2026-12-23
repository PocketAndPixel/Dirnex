import AppKit

/// Where a drag over the grid would drop: into the folder one tile stands for, or the pane's own.
enum GridDropTarget: Equatable {
    case row(Int)
    case pane
}

/// A drag over the grid. The pane says what a drop would come to (`PanelViewController+Drop`), and the
/// grid finds the tile, shows where the drop would land, and scrolls near its edges.
extension GridPaneView {
    func isDropTarget(_ row: Int) -> Bool { dropTarget == .row(row) }

    func dropTargetChanged(from old: GridDropTarget?) {
        for case let .row(row) in [old, dropTarget].compactMap({ $0 }) {
            tile(atRow: row)?.isDropTarget = isDropTarget(row)
        }
        if dropTarget == .pane {
            dropBorder.frame = visibleRect
            addSubview(dropBorder)
        } else {
            dropBorder.removeFromSuperview()
        }
    }

    private func dropPlan(for info: any NSDraggingInfo) -> PanelViewController.DropPlan? {
        let row = geometry.row(at: convert(info.draggingLocation, from: nil))
        return (dataSource as? any GridPaneDataSource)?.dropPlan(info, onRow: row)
    }

    // MARK: - NSDraggingDestination

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        lastDropScroll = ProcessInfo.processInfo.systemUptime
        return draggingUpdated(sender)
    }

    /// Sent again and again while the pointer rests, which is what keeps the grid scrolling.
    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        let now = ProcessInfo.processInfo.systemUptime
        scrollUnderDrag(at: convert(sender.draggingLocation, from: nil), after: now - lastDropScroll)
        lastDropScroll = now
        let plan = dropPlan(for: sender)
        dropTarget = plan.map { $0.highlightRow.map(GridDropTarget.row) ?? .pane }
        if dropTarget == .pane { dropBorder.frame = visibleRect }
        return plan?.operation ?? []
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        dropTarget = nil
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        dropTarget = nil
    }

    override func prepareForDragOperation(_ sender: any NSDraggingInfo) -> Bool { true }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        dropTarget = nil
        guard let plan = dropPlan(for: sender) else { return false }
        (dataSource as? any GridPaneDataSource)?.performDrop(plan)
        return true
    }

    override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {}

    // MARK: - Scrolling under a drag

    /// How near an edge a drag scrolls the grid, and how fast it does at the edge itself, in points a
    /// second. The top and the bottom edge, and in Brief view the left and the right.
    private static let scrollBand: CGFloat = 28
    private static let scrollSpeed: CGFloat = 1200

    /// Scroll for a drag at `point`, `elapsed` seconds after the last time: the nearer the edge, the
    /// faster. By the time and not by the call, since a moving pointer calls far more often.
    func scrollUnderDrag(at point: NSPoint, after elapsed: TimeInterval) {
        guard let clip = enclosingScrollView?.contentView else { return }
        let shown = visibleRect
        let isSideways = brief != nil
        let before = Self.scrollBand - (isSideways ? point.x - shown.minX : point.y - shown.minY)
        let after = Self.scrollBand - (isSideways ? shown.maxX - point.x : shown.maxY - point.y)
        let depth = before > 0 ? -min(before, Self.scrollBand) : max(min(after, Self.scrollBand), 0)
        guard depth != 0 else { return }
        let step = depth / Self.scrollBand * Self.scrollSpeed * CGFloat(min(max(elapsed, 0), 0.1))
        var origin = clip.bounds.origin
        if isSideways {
            origin.x = min(max(origin.x + step, 0), max(bounds.width - clip.bounds.width, 0))
        } else {
            origin.y = min(max(origin.y + step, 0), max(bounds.height - clip.bounds.height, 0))
        }
        guard origin != clip.bounds.origin else { return }
        clip.scroll(to: origin)
        enclosingScrollView?.reflectScrolledClipView(clip)
    }
}
