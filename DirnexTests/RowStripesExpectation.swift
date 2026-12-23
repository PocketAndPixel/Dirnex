import AppKit
import Testing

@testable import Dirnex

/// That `table`, laid out with `rows` rows, has every other row striped and the stripes carried on below
/// them, each with its corners cut off and `inset` points from the table's sides.
@MainActor
func expectRowStripes(
    in table: NSTableView, rows: Int, inset: CGFloat = 0,
    sourceLocation: SourceLocation = #_sourceLocation
) throws {
    // AppKit's own are square, and would be drawn as well.
    #expect(!table.usesAlternatingRowBackgroundColors, sourceLocation: sourceLocation)
    #expect(table.numberOfRows == rows, sourceLocation: sourceLocation)
    var misstriped: [Int] = []
    table.enumerateAvailableRowViews { view, row in
        if (view as? RoundedRowView)?.isStriped != !row.isMultiple(of: 2) { misstriped.append(row) }
    }
    #expect(misstriped.isEmpty, "of \(rows) rows", sourceLocation: sourceLocation)

    let height = table.rowHeight + table.intercellSpacing.height
    let under = try #require(
        table.subviews.first { $0 is RowStripesView }, sourceLocation: sourceLocation
    )
    #expect(under.frame.minY == CGFloat(rows) * height, sourceLocation: sourceLocation)
    #expect(under.frame.maxY == table.bounds.maxY, sourceLocation: sourceLocation)
    #expect(under.frame.width == table.bounds.width, sourceLocation: sourceLocation)
    guard under.frame.height > 0 else { return }

    // A press there is the table's.
    let point = NSPoint(x: under.frame.midX, y: under.frame.midY)
    #expect(
        table.hitTest(table.convert(point, to: table.superview)) === table,
        sourceLocation: sourceLocation
    )

    let scale: CGFloat = 2
    let drawn = try BitmapPixels(capturing: under, scale: scale)
    let rowPixels = Int(height * scale), side = Int(inset * scale)
    let wrong = (0..<(drawn.height / rowPixels)).filter { index in
        let top = index * rowPixels, middle = top + rowPixels / 2
        let isStriped = !(rows + index).isMultiple(of: 2)
        return (drawn.rgba(x: side + 1, y: middle).w > 0) != isStriped
            || (side > 0 && drawn.rgba(x: side - 1, y: middle).w > 0)
            || drawn.rgba(x: side, y: top).w > 0
            || drawn.rgba(x: drawn.width - 1 - side, y: top + rowPixels - 1).w > 0
    }
    #expect(wrong.isEmpty, "stripes under \(rows) rows", sourceLocation: sourceLocation)
}
