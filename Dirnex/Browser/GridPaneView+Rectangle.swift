import AppKit
import DirnexCore

/// The rectangle being drawn over the grid's tiles.
@MainActor
struct GridRectangle {
    /// Where it was begun, in the grid's own coordinates, so that scrolling makes it longer.
    let start: NSPoint
    /// The last event that moved it. The grid goes on scrolling under a pointer held still outside it.
    var event: NSEvent
    /// The rows under it. `nil` until the first are known.
    var rows: IndexSet?
    let view = GridOutlineView(.rectangle)
    let timer: Timer
}

/// A drag that starts between the tiles draws a rectangle, and the pane marks what it covers
/// (`PanelViewController+MarkingRectangle`).
extension GridPaneView {
    /// How often a pointer held still past the edge scrolls the grid by its distance from it, which is
    /// what `NSView.autoscroll` does at each call.
    private static let scrollInterval: TimeInterval = 0.05

    func beginRectangle(from event: NSEvent) {
        // A press with ⌘ or ⇧ held has not given the pane the keyboard.
        window?.makeFirstResponder(self)
        let timer = Timer(timeInterval: Self.scrollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scrollRectangle() }
        }
        RunLoop.main.add(timer, forMode: .common)
        let rectangle = GridRectangle(
            start: convert(event.locationInWindow, from: nil), event: event, timer: timer
        )
        rectangle.view.frame = NSRect(origin: rectangle.start, size: .zero)
        addSubview(rectangle.view)
        self.rectangle = rectangle
        let flips = event.modifierFlags.contains(.command)
        inputDelegate?.paneSurface(self, marking: .began(flipping: flips))
    }

    /// Stretch the rectangle to where `event` is, scrolling when that is past the edge.
    func drawRectangle(to event: NSEvent) {
        guard var rectangle else { return }
        autoscroll(with: event)
        let point = convert(event.locationInWindow, from: nil)
        let end = NSPoint(
            x: min(max(point.x, bounds.minX), bounds.maxX),
            y: min(max(point.y, bounds.minY), bounds.maxY)
        )
        let frame = NSRect(
            x: min(rectangle.start.x, end.x), y: min(rectangle.start.y, end.y),
            width: abs(end.x - rectangle.start.x), height: abs(end.y - rectangle.start.y)
        )
        rectangle.view.frame = frame
        rectangle.event = event
        let rows = geometry.rows(touching: frame)
        let isNew = rows != rectangle.rows
        rectangle.rows = rows
        self.rectangle = rectangle
        if isNew { inputDelegate?.paneSurface(self, marking: .covers(rows)) }
    }

    /// Go on scrolling while the pointer rests past the edge, where it sends no events.
    func scrollRectangle() {
        guard let rectangle else { return }
        let point = convert(rectangle.event.locationInWindow, from: nil)
        if !visibleRect.contains(point) { drawRectangle(to: rectangle.event) }
    }

    /// Take the rectangle away and say how it ended. Nothing happens when there is none.
    func endRectangle(_ end: MarkingRectangle) {
        guard let rectangle else { return }
        self.rectangle = nil
        rectangle.timer.invalidate()
        rectangle.view.removeFromSuperview()
        inputDelegate?.paneSurface(self, marking: end)
    }
}

/// An outline drawn over the tiles: the marking rectangle, or the border around the pane while a drop
/// would land in its folder. It takes no presses.
///
/// A subview of the grid's own. The collection view keeps one it did not make through a reload and a
/// scroll, and puts new tiles below it (probed 2026-12-23).
final class GridOutlineView: NSView {
    enum Style {
        case rectangle
        case pane
    }

    private let style: Style

    init(_ style: Style) {
        self.style = style
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let color = NSColor.controlAccentColor
        layer?.borderColor = color.cgColor
        layer?.borderWidth = style == .rectangle ? 1 : 2
        layer?.backgroundColor = style == .rectangle ? color.withAlphaComponent(0.15).cgColor : nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
