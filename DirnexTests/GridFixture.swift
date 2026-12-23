import AppKit

@testable import Dirnex

/// A grid of 100 tiles in a scroll view, three columns wide and two lines and a bit tall, whose calls
/// are recorded. A tile is named after its row.
///
/// In a window from the start, since a collection view in none lays its tiles out and stays the size of
/// the scroll view, so nothing scrolls (measured 2026-12-22). Kept for the run, as its window is: a
/// collection view holds its data source weakly, and one laid out after that has gone raises
/// "indexPath out of bounds" from inside AppKit, during whichever test is running by then.
@MainActor
final class GridFixture: NSObject, GridPaneDataSource {
    /// Three tiles and their spacing, with room to spare: 468 points hold three of 152.
    static let size = NSSize(width: 468, height: 400)

    let grid = GridPaneView()
    let recorder = KeyRecorder()
    let scrollView = NSScrollView(frame: NSRect(origin: .zero, size: GridFixture.size))
    let window = KeyedWindow.make()
    var rows: Int
    /// The rows whose tile was filled in, in order.
    var filled: [Int] = []
    var names: [Int: String] = [:]
    /// The row being renamed, and every name an edit ended with.
    var renaming: Int?
    var typed: [String] = []
    /// The items of each drag that would have started.
    var drags: [[NSDraggingItem]] = []
    /// What a drop on each row would do, `nil` being the space between tiles.
    var plans: [Int?: PanelViewController.DropPlan] = [:]
    var dropped: [PanelViewController.DropPlan] = []
    /// What the rows are measured by when this is a Brief view, or `nil` for a grid.
    var brief: BriefMetrics?

    private static var retained: [GridFixture] = []

    /// `focused` gives it the keyboard first, so that a click has only the click to report.
    init(rows: Int = 100, cursor: Int = 0, focused: Bool = false, brief: BriefMetrics? = nil) {
        self.rows = rows
        self.brief = brief
        super.init()
        Self.retained.append(self)
        scrollView.hasVerticalScroller = brief == nil
        scrollView.hasHorizontalScroller = brief != nil
        scrollView.scrollerStyle = .overlay
        grid.dataSource = self
        grid.inputDelegate = recorder
        grid.startDrag = { [unowned self] items, _ in
            drags.append(items)
            return nil
        }
        scrollView.documentView = grid
        window.contentView?.addSubview(scrollView)
        grid.reloadRows()
        layOut()
        if rows > 0 { grid.placeCursor(onRow: cursor) }
        grid.scrollRowToVisible(cursor)
        layOut()
        if focused { window.makeFirstResponder(grid) }
        recorder.calls = []
        filled = []
    }

    func layOut() {
        scrollView.layoutSubtreeIfNeeded()
        grid.layoutSubtreeIfNeeded()
    }

    /// Give the pane another width, as the divider between two panes does.
    func resize(toWidth width: CGFloat) {
        scrollView.setFrameSize(NSSize(width: width, height: scrollView.frame.height))
        layOut()
    }

    /// How far below the top of the view `row`'s tile is drawn.
    func offsetOnScreen(ofRow row: Int) -> CGFloat {
        grid.rect(ofRow: row).minY - scrollView.contentView.bounds.minY
    }

    /// A press or a release over the middle of `row`'s tile, or in the space at the grid's edge.
    func mouse(
        _ type: NSEvent.EventType, onRow row: Int?, _ flags: NSEvent.ModifierFlags = [],
        clicks: Int = 1
    ) throws -> NSEvent {
        let rect = row.map { grid.rect(ofRow: $0) } ?? .zero
        let point = row == nil ? NSPoint(x: 1, y: grid.visibleRect.minY + 1)
            : NSPoint(x: rect.midX, y: rect.midY)
        return try mouse(type, at: point, flags, clicks: clicks)
    }

    /// The same at a point of the grid's.
    func mouse(
        _ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags = [],
        clicks: Int = 1
    ) throws -> NSEvent {
        guard let event = NSEvent.mouseEvent(
            with: type, location: grid.convert(point, to: nil), modifierFlags: flags, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
            clickCount: clicks, pressure: 1
        ) else { throw CocoaError(.featureUnsupported) }
        return event
    }

    // MARK: - The rows

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        rows
    }

    func collectionView(
        _ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: FileTileItem.identifier, for: indexPath)
        if let tile = (item as? FileTileItem)?.tile { fill(tile, forRow: indexPath.item) }
        return item
    }

    func briefMetrics() -> BriefMetrics? { brief }

    func fill(_ tile: FileTileView, forRow row: Int) {
        filled.append(row)
        tile.briefDensity = brief?.density
        tile.content = FileTileContent(name: names[row] ?? "name \(row)")
        tile.cursor = grid.cursorLook(forRow: row)
        tile.isDropTarget = grid.isDropTarget(row)
    }

    func nameBeingEdited(atRow row: Int) -> (name: String, delegate: any NSTextFieldDelegate)? {
        row == renaming ? (names[row] ?? "name \(row)", self) : nil
    }

    /// Row 0 stands for `..`, which carries nothing.
    func dragWriter(forRow row: Int) -> (any NSPasteboardWriting)? {
        guard row > 0 else { return nil }
        let item = NSPasteboardItem()
        item.setString("name \(row)", forType: .string)
        return item
    }

    func dropPlan(_ info: any NSDraggingInfo, onRow row: Int?) -> PanelViewController.DropPlan? {
        plans[row]
    }

    func performDrop(_ plan: PanelViewController.DropPlan) { dropped.append(plan) }
}

extension GridFixture: NSTextFieldDelegate {
    func controlTextDidEndEditing(_ notification: Notification) {
        typed.append((notification.object as? NSTextField)?.stringValue ?? "")
        let row = renaming ?? -1
        renaming = nil
        grid.reloadRow(row)
    }
}

/// A window that is the key one when a test says so. The test host is never the active app, so its
/// windows never are.
final class KeyedWindow: NSWindow {
    var isKey = true {
        didSet {
            NotificationCenter.default.post(
                name: isKey ? NSWindow.didBecomeKeyNotification : NSWindow.didResignKeyNotification,
                object: self
            )
        }
    }

    override var isKeyWindow: Bool { isKey }

    override func noResponder(for eventSelector: Selector) {}

    static func make() -> KeyedWindow {
        let window = KeyedWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        RetainedWindows.all.append(window)
        return window
    }
}
