import Foundation

/// Where the rows of Brief view go (PLAN.md §M47 Slice 8): names in columns, filled downwards and
/// scrolled sideways, Total Commander's other shape.
///
/// **It is the grid turned on its side.** A column here is a line there, so ↓ is the grid's → and → its ↓,
/// and every rule of ``GridGeometry`` holds: an arrow lands on what is drawn there, ↓ runs on into the
/// next column, → over a last column too short to have a row beside goes to its last one, and a rectangle
/// covers what it reaches into. Two things are Brief view's own. Rows are exactly as tall as asked and
/// touch, as a list's do, and what is left under the last one stays empty.
///
/// And **it is scrolled by whole columns**, with the cut-off one at the right. A name cut off at its start
/// says nothing, while one cut off at its end can still be read.
public struct BriefGeometry: PaneGeometry, Equatable {
    /// What the scroll view shows of it at once.
    public let viewport: CGSize
    private let turned: GridGeometry

    /// `row` is the size of one row, and `gap` the space between two columns, half of it left around the
    /// edges. A pane shorter than a row still has one in each column.
    public init(rowCount: Int, viewport: CGSize, row: CGSize, gap: CGFloat) {
        self.viewport = CGSize(width: max(viewport.width, 1), height: max(viewport.height, 1))
        let height = max(row.height, 1)
        let rows = max(Int(self.viewport.height / height), 1)
        turned = GridGeometry(
            rowCount: rowCount,
            width: CGFloat(rows) * height,
            tile: CGSize(width: height, height: row.width),
            spacing: 0,
            lineSpacing: gap
        )
    }

    public var rowCount: Int { turned.rowCount }

    public var tile: CGSize { turned.tile.turned }

    public var rowsPerLine: Int { turned.columns }

    /// How many columns the rows take.
    public var columnCount: Int { turned.lineCount }

    /// As wide as it takes to scroll the last column in with a whole one at the left, so a little of the
    /// end can be empty.
    public var contentSize: CGSize {
        CGSize(
            width: max(turned.contentSize.height, lastOffset + viewport.width),
            height: viewport.height
        )
    }

    // MARK: - Rows and rectangles

    public func frame(ofRow row: Int) -> CGRect { turned.frame(ofRow: row).turned }

    public func row(at point: CGPoint) -> Int? { turned.row(at: point.turned) }

    public func rows(touching rect: CGRect) -> IndexSet { turned.rows(touching: rect.turned) }

    // MARK: - Keys

    public func row(_ move: GridGeometry.Move, from row: Int) -> Int? {
        turned.row(move.turned, from: row)
    }

    /// The columns wholly on screen less one, which stays to keep the place, and at least one.
    public func pageStep(in size: CGSize) -> Int { turned.pageStep(height: size.width) }

    // MARK: - Scrolling

    /// All of what to show and not the row alone, so that the column at the left is a whole one. What is on
    /// screen already, when the row's column is.
    public func area(showing row: Int, from visible: CGRect) -> CGRect {
        CGRect(
            x: offset(showing: row, from: visible.minX, width: visible.width), y: 0,
            width: visible.width, height: viewport.height
        )
    }

    public func origin(
        keeping row: Int, from old: any PaneGeometry, in visible: CGRect
    ) -> CGPoint {
        let moved = frame(ofRow: row).minX - old.frame(ofRow: row).minX
        let kept = wholeColumns(from: visible.minX + moved)
        return CGPoint(x: offset(showing: row, from: kept, width: visible.width), y: 0)
    }

    /// Where a wheel's notch scrolls to from `offset`: a column on, or back for a negative number, and to
    /// the nearest whole one that way from between two. Within a point of one counts as on it, or a notch
    /// would be spent on that.
    public func offset(from offset: CGFloat, scrollingBy columns: Int) -> CGFloat {
        let place = offset / columnWidth
        let nearest = place.rounded()
        let isOnOne = abs(nearest * columnWidth - offset) < 1
        let whole = isOnOne ? nearest : place.rounded(columns > 0 ? .down : .up)
        return min(max((whole + CGFloat(columns)) * columnWidth, 0), lastOffset)
    }

    /// How far to be scrolled for the column of `row` to be on screen, moving as few columns as that takes.
    private func offset(showing row: Int, from offset: CGFloat, width: CGFloat) -> CGFloat {
        guard (0..<rowCount).contains(row) else { return offset }
        let left = CGFloat(row / rowsPerLine) * columnWidth
        if left < offset || columnWidth > width { return left }
        guard left + columnWidth > offset + width else { return offset }
        return wholeColumns(from: left + columnWidth - width)
    }

    /// A column and the space beside it, which is what the view is scrolled by.
    private var columnWidth: CGFloat { turned.lineHeight }

    /// The start of the first column at `offset` or after, held inside what there is to scroll.
    private func wholeColumns(from offset: CGFloat) -> CGFloat {
        min(max((offset / columnWidth).rounded(.up) * columnWidth, 0), lastOffset)
    }

    /// The furthest there is to scroll: the last column on screen, and a whole one at the left.
    private var lastOffset: CGFloat {
        let past = max(turned.contentSize.height - viewport.width, 0)
        let columns = min((past / columnWidth).rounded(.up), CGFloat(max(columnCount - 1, 0)))
        return columns * columnWidth
    }
}

// MARK: - Turning

/// Across for down: the same place with its two directions exchanged.
private extension CGPoint {
    var turned: CGPoint { CGPoint(x: y, y: x) }
}

private extension CGSize {
    var turned: CGSize { CGSize(width: height, height: width) }
}

private extension CGRect {
    /// A null rectangle stays one, since its origin is at infinity and turning it would make another.
    var turned: CGRect {
        isNull ? self : CGRect(x: minY, y: minX, width: height, height: width)
    }
}

private extension GridGeometry.Move {
    var turned: GridGeometry.Move {
        switch self {
        case .left: .up
        case .right: .down
        case .up: .left
        case .down: .right
        }
    }
}
