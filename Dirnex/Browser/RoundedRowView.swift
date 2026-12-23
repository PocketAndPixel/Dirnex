import AppKit

/// A table's row whose fills have rounded corners: the selection, the row a drop would go into, and the
/// gray of every other row (``RowStripes``).
///
/// The selection is AppKit's own drawing, clipped, so its color is the system's in every state. Selected
/// rows next to each other make one block, rounded at its ends, as in AppKit's inset tables.
class RoundedRowView: NSTableRowView {
    /// Whether this is one of every other row, which are gray. Kept by the table it is in
    /// (``StripedTableView``), so one that has no stripes leaves it off.
    var isStriped = false {
        didSet {
            guard isStriped != oldValue else { return }
            needsDisplay = true
        }
    }

    /// The two below change the corners of a selected row, which itself stays as it was.
    override var isPreviousRowSelected: Bool {
        didSet {
            guard isPreviousRowSelected != oldValue else { return }
            needsDisplay = true
        }
    }

    override var isNextRowSelected: Bool {
        didSet {
            guard isNextRowSelected != oldValue else { return }
            needsDisplay = true
        }
    }

    /// The row a table makes for itself when its delegate gives it none, which it asks `makeView` for
    /// under this name. `nil` for a cell's.
    static func template(for identifier: NSUserInterfaceItemIdentifier) -> NSView? {
        guard identifier == NSTableView.rowViewIdentifier else { return nil }
        let row = RoundedRowView()
        row.identifier = identifier
        return row
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard isStriped else { return }
        RowStripes.color.setFill()
        RowStripes.outline(fillFrame).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        clipped(to: selectionOutline) { super.drawSelection(in: dirtyRect) }
    }

    /// AppKit fills the row as it does a selected one.
    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        clipped(to: RowStripes.outline(fillFrame)) {
            super.drawDraggingDestinationFeedback(in: dirtyRect)
        }
    }

    private var fillFrame: NSRect {
        bounds.insetBy(dx: RowStripes.inset(in: self), dy: 0)
    }

    /// Reaching past the row on the side of a selected neighbor, so the corners there are out of it.
    var selectionOutline: NSBezierPath {
        var frame = fillFrame
        if isPreviousRowSelected {
            frame.origin.y -= RowStripes.cornerRadius
            frame.size.height += RowStripes.cornerRadius
        }
        if isNextRowSelected { frame.size.height += RowStripes.cornerRadius }
        return RowStripes.outline(frame)
    }

    func clipped(to outline: NSBezierPath, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        outline.addClip()
        draw()
    }
}
