import Foundation

/// Where the tiles of a grid go, which of them a rectangle covers, and where an arrow key takes the
/// cursor (PLAN.md §M47 Slice 3). Brief view's is ``BriefGeometry``.
///
/// One value for all three, so the tile an arrow lands on is always the one drawn there: the view lays
/// its tiles out from ``frame(ofRow:)`` and hands its keys to ``row(_:from:)``. It holds no list and
/// does no I/O. A new width or a new tile is a new value.
///
/// **A row is a position in what the pane displays**, as in the list, with `..` as row 0 where there is
/// one. Rows fill a line from the left and lines go down.
///
/// The width is shared out evenly: every column is a cell of the same width with the tile in the middle
/// of it, so a wider pane spreads its tiles until one more fits. The number of columns comes from the
/// width alone and not from how many rows there are, so a folder of three files keeps the places the
/// first three of a hundred have. Coordinates are flipped, as in the pane's views: `y` grows downwards.
public struct GridGeometry: Sendable, Equatable {
    /// An arrow key.
    public enum Move: Sendable, CaseIterable {
        case left, right, up, down
    }

    public let rowCount: Int
    public let width: CGFloat
    /// The size of one tile, name and padding included.
    public let tile: CGSize
    /// The least space between two tiles side by side. Half of it is left around the edges.
    public let spacing: CGFloat
    /// The exact space between two lines, with half of it left around the edges too.
    let lineSpacing: CGFloat
    public let columns: Int

    /// `width` is the width there is to fill. One narrower than a tile still has a column, drawn from
    /// the left edge and cut off at the right. `spacing` is the space between two tiles and between two
    /// lines alike.
    public init(rowCount: Int, width: CGFloat, tile: CGSize, spacing: CGFloat) {
        self.init(
            rowCount: rowCount, width: width, tile: tile, spacing: spacing, lineSpacing: spacing
        )
    }

    /// The two spaces apart, for ``BriefGeometry``, whose rows touch while its columns do not.
    init(rowCount: Int, width: CGFloat, tile: CGSize, spacing: CGFloat, lineSpacing: CGFloat) {
        self.rowCount = max(rowCount, 0)
        self.width = max(width, 1)
        self.tile = CGSize(width: max(tile.width, 1), height: max(tile.height, 1))
        self.spacing = max(spacing, 0)
        self.lineSpacing = max(lineSpacing, 0)
        columns = max(Int(self.width / (self.tile.width + self.spacing)), 1)
    }

    /// How many lines the rows take.
    public var lineCount: Int { (rowCount + columns - 1) / columns }

    /// The size of everything, which is what the scroll view scrolls.
    public var contentSize: CGSize {
        CGSize(width: width, height: CGFloat(lineCount) * lineHeight)
    }

    // MARK: - Tiles and rectangles

    /// Where `row`'s tile is drawn, or an empty rectangle for a row that is not there.
    public func frame(ofRow row: Int) -> CGRect {
        guard (0..<rowCount).contains(row) else { return .zero }
        return CGRect(
            x: leftEdge(ofColumn: row % columns),
            y: topEdge(ofLine: row / columns),
            width: tile.width,
            height: tile.height
        )
    }

    /// The row whose tile is at `point`, or `nil` for the space between tiles and past the last one.
    public func row(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.x < width, point.y >= 0, point.y < contentSize.height else { return nil }
        let column = min(Int(point.x / cellWidth), columns - 1)
        let row = Int(point.y / lineHeight) * columns + column
        return frame(ofRow: row).contains(point) ? row : nil
    }

    /// The rows whose tiles `rect` reaches into: those on screen for the visible rectangle, and those
    /// to mark for one drawn with the mouse. Reaching only the space between tiles counts for none, and
    /// so does touching a tile's edge. A rectangle with no width or no height is the line it draws.
    public func rows(touching rect: CGRect) -> IndexSet {
        guard rowCount > 0, !rect.isNull else { return [] }
        let touched = (0..<columns).filter { column in
            let left = leftEdge(ofColumn: column)
            return left < rect.maxX && left + tile.width > rect.minX
        }
        guard let first = touched.first, let last = touched.last else { return [] }
        var rows = IndexSet()
        for line in lines(from: rect.minY, to: rect.maxY) {
            let start = line * columns
            let end = min(start + last, rowCount - 1)
            if start + first <= end { rows.insert(integersIn: (start + first)...end) }
        }
        return rows
    }

    /// The lines whose tiles reach into the band from `top` to `bottom`. Held inside the grid before
    /// it becomes a number of lines, since a view may ask about a rectangle with no end.
    private func lines(from top: CGFloat, to bottom: CGFloat) -> Range<Int> {
        let count = CGFloat(lineCount)
        var first = Int(min(max(top / lineHeight, 0), count))
        var end = Int(min(max((bottom / lineHeight).rounded(.up), 0), count))
        // The band can start in the space under a line's tiles, or end in the space over them.
        if first < end, topEdge(ofLine: first) + tile.height <= top { first += 1 }
        if first < end, topEdge(ofLine: end - 1) >= bottom { end -= 1 }
        return first..<max(first, end)
    }

    // MARK: - Keys

    /// The row an arrow takes the cursor to from `row`, or `nil` when there are none.
    ///
    /// ← and → go one tile along the listing, so → at the end of a line goes on to the start of the
    /// next. ↑ and ↓ go one line and keep the column. Where the last line is too short to have a tile
    /// below, ↓ goes to its last one, so that every row can be reached with ↓. At either end the cursor
    /// stays. From no row at all, any arrow goes to the first.
    public func row(_ move: Move, from row: Int) -> Int? {
        guard rowCount > 0 else { return nil }
        guard (0..<rowCount).contains(row) else { return 0 }
        let last = rowCount - 1
        switch move {
        case .left: return max(row - 1, 0)
        case .right: return min(row + 1, last)
        case .up: return row < columns ? row : row - columns
        case .down: return row / columns == last / columns ? row : min(row + columns, last)
        }
    }

    /// How many rows Page Up and Page Down move with `height` on screen: the lines wholly in it less
    /// one, which stays to keep the place, and at least one line. Whole lines, so that a page keeps the
    /// column.
    public func pageStep(height: CGFloat) -> Int {
        let wholeLines = Int(min(max(height / lineHeight, 0), CGFloat(lineCount)))
        return max(wholeLines - 1, 1) * columns
    }

    // MARK: - Scrolling

    /// How far down to be scrolled for `row` to stay where it was on screen, when this grid replaces
    /// `old`, which was scrolled down by `offset`, in a view of `height`.
    ///
    /// A new width can change the number of columns, and then every tile moves to another line: in a
    /// folder of 100 000 files, going from seven columns to six at the middle moves a tile by more than a
    /// thousand lines. A new size of tile moves them all as well. Left where it was scrolled to, the view
    /// would be showing other files. Held inside the grid, so near either end the row moves by as little
    /// as that takes.
    ///
    /// A tile that was wholly on screen is still so when it has grown, moving up as far as that takes, or
    /// it would be cut off at the bottom just when somebody wanted to see more of it. One cut off at the
    /// top keeps the same share of itself cut off.
    public func offset(
        keeping row: Int,
        from old: any PaneGeometry,
        scrolledTo offset: CGFloat,
        height: CGFloat
    ) -> CGFloat {
        var onScreen = old.frame(ofRow: row).minY - offset
        if onScreen < 0 {
            onScreen *= tile.height / old.tile.height
        } else if onScreen + old.tile.height <= height {
            onScreen = max(min(onScreen, height - tile.height), 0)
        }
        let wanted = frame(ofRow: row).minY - onScreen
        return min(max(wanted, 0), max(contentSize.height - height, 0))
    }

    // MARK: - Arithmetic

    private var cellWidth: CGFloat { width / CGFloat(columns) }

    var lineHeight: CGFloat { tile.height + lineSpacing }

    /// Down to a whole point, so that a picture is never drawn between pixels.
    private func leftEdge(ofColumn column: Int) -> CGFloat {
        max((CGFloat(column) * cellWidth + (cellWidth - tile.width) / 2).rounded(.down), 0)
    }

    private func topEdge(ofLine line: Int) -> CGFloat {
        CGFloat(line) * lineHeight + lineSpacing / 2
    }
}

extension GridGeometry: PaneGeometry {
    public var rowsPerLine: Int { columns }

    public func pageStep(in size: CGSize) -> Int { pageStep(height: size.height) }

    public func area(showing row: Int, from visible: CGRect) -> CGRect {
        frame(ofRow: row).insetBy(dx: 0, dy: -lineSpacing / 2)
    }

    public func origin(
        keeping row: Int, from old: any PaneGeometry, in visible: CGRect
    ) -> CGPoint {
        CGPoint(x: 0, y: offset(
            keeping: row, from: old, scrolledTo: visible.minY, height: visible.height
        ))
    }
}
