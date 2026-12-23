import AppKit

/// The gray of every other row in a table, with the rounded corners of Brief view's cursor.
///
/// It is drawn here because AppKit's cannot be rounded. With `usesAlternatingRowBackgroundColors` a table
/// paints the space under its last row in a private view of its own, in square stripes. So a striped table
/// leaves that off: ``RoundedRowView`` draws the stripe of a row, and ``RowStripesView`` those under the last.
enum RowStripes {
    static let cornerRadius = BriefMetrics.cornerRadius

    /// AppKit's own color for every other row, translucent in dark.
    static var color: NSColor {
        NSColor.alternatingContentBackgroundColors.last ?? .controlBackgroundColor
    }

    /// The second row and every other one after it, as AppKit has them.
    static func isStriped(_ row: Int) -> Bool {
        !row.isMultiple(of: 2)
    }

    /// How far a fill stays from the sides of the table `view` is in: not at all, unless there is a border
    /// around the table, which would hide the corners. The text starts 8 points in.
    static func inset(in view: NSView) -> CGFloat {
        (view.enclosingScrollView?.borderType ?? .noBorder) == .noBorder ? 0 : 4
    }

    static func outline(_ row: NSRect) -> NSBezierPath {
        NSBezierPath(roundedRect: row, xRadius: cornerRadius, yRadius: cornerRadius)
    }
}

/// The stripes from a table's last row down to its bottom, in step with the rows above, which it also tells
/// which of them are striped.
final class RowStripesView: NSView {
    /// The row the first stripe would belong to, which is the number of rows there are.
    private var firstRow = 0
    private var rowHeight: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        // The last stripe is cut off at the bottom of the table, as a row is.
        clipsToBounds = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    /// A press under the rows is the table's.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Takes the space under the rows of `table`. Called in the table's layout, where AppKit places its own
    /// view for this (docs/NOTES.md ▸ Drawing rows and cells).
    func follow(_ table: NSTableView) {
        if superview !== table { table.addSubview(self, positioned: .below, relativeTo: nil) }
        table.enumerateAvailableRowViews { view, row in
            (view as? RoundedRowView)?.isStriped = RowStripes.isStriped(row)
        }
        let rows = table.numberOfRows
        let top = rows > 0 ? table.rect(ofRow: rows - 1).maxY : 0
        let under = NSRect(
            x: 0, y: top, width: table.bounds.width, height: max(table.bounds.maxY - top, 0)
        )
        let height = table.rowHeight + table.intercellSpacing.height
        guard under != frame || rows != firstRow || height != rowHeight else { return }
        frame = under
        firstRow = rows
        rowHeight = height
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let dirty = dirtyRect.intersection(bounds)
        guard rowHeight > 0, !dirty.isEmpty else { return }
        RowStripes.color.setFill()
        let inset = RowStripes.inset(in: self)
        let first = Int(dirty.minY / rowHeight)
        let end = Int((dirty.maxY / rowHeight).rounded(.up))
        for index in first..<end where RowStripes.isStriped(firstRow + index) {
            RowStripes.outline(
                NSRect(x: 0, y: CGFloat(index) * rowHeight, width: bounds.width, height: rowHeight)
                    .insetBy(dx: inset, dy: 0)
            ).fill()
        }
    }
}
