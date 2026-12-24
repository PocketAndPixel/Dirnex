import Foundation
import Testing

@testable import DirnexCore

/// Where a grid's tiles go, which a rectangle covers and where the arrows lead (PLAN.md §M47 Slice 3).
@Suite("Grid geometry")
struct GridGeometryTests {
    /// Tiles of 100 × 120 with 10 between them, so a cell needs 110 and a line takes 130.
    private static func grid(rows: Int, width: CGFloat = 330) -> GridGeometry {
        GridGeometry(
            rowCount: rows,
            width: width,
            tile: CGSize(width: 100, height: 120),
            spacing: 10
        )
    }

    /// Widths either side of a column's worth, and row counts either side of a full line.
    private static let grids: [GridGeometry] = [60, 110, 219, 220, 330, 451.5, 1000].flatMap { width in
        [0, 1, 2, 3, 7, 24, 25].map { grid(rows: $0, width: width) }
    }

    // MARK: - Layout

    @Test("as many columns as fit, and one where none does", arguments: [
        (width: 60.0, columns: 1), (109, 1), (110, 1), (219, 1), (220, 2), (329, 2), (330, 3),
        (1100, 10)
    ])
    func columnsFit(width: Double, columns: Int) {
        #expect(Self.grid(rows: 50, width: width).columns == columns)
    }

    @Test("the columns do not depend on how many rows there are")
    func fewRowsKeepTheirPlaces() {
        let few = Self.grid(rows: 2, width: 700)
        let many = Self.grid(rows: 200, width: 700)
        #expect(few.columns == many.columns)
        #expect((0..<2).map(few.frame(ofRow:)) == (0..<2).map(many.frame(ofRow:)))
    }

    @Test("rows fill a line from the left, and lines go down")
    func readingOrder() {
        let grid = Self.grid(rows: 7)
        #expect(grid.lineCount == 3)
        #expect(grid.contentSize == CGSize(width: 330, height: 390))
        #expect(grid.frame(ofRow: 0) == CGRect(x: 5, y: 5, width: 100, height: 120))
        #expect(grid.frame(ofRow: 2) == CGRect(x: 225, y: 5, width: 100, height: 120))
        #expect(grid.frame(ofRow: 3) == CGRect(x: 5, y: 135, width: 100, height: 120))
        #expect(grid.frame(ofRow: 6) == CGRect(x: 5, y: 265, width: 100, height: 120))
    }

    @Test("tiles stay inside the width, on whole points, with the spacing between them")
    func tilesDoNotCrowd() {
        for grid in Self.grids where grid.width >= 110 {
            let bounds = CGRect(origin: .zero, size: grid.contentSize)
            let frames = (0..<grid.rowCount).map(grid.frame(ofRow:))
            for (row, frame) in frames.enumerated() {
                #expect(bounds.contains(frame))
                #expect(frame.minX == frame.minX.rounded())
                guard row > 0, row % grid.columns != 0 else { continue }
                // Rounding down may take up to a point off a gap.
                #expect(frame.minX - frames[row - 1].maxX > grid.spacing - 1)
            }
        }
    }

    @Test("a pane narrower than a tile draws it from the left edge")
    func narrowPane() {
        #expect(Self.grid(rows: 3, width: 60).frame(ofRow: 1).origin == CGPoint(x: 0, y: 135))
    }

    @Test("a row that is not there has no frame")
    func missingRow() {
        #expect(Self.grid(rows: 7).frame(ofRow: 7) == .zero)
        #expect(Self.grid(rows: 7).frame(ofRow: -1) == .zero)
        #expect(Self.grid(rows: 0).contentSize.height == 0)
    }

    // MARK: - Rectangles and points

    /// The arithmetic against the plain question, asked of every tile.
    @Test("a rectangle covers exactly the tiles it reaches into")
    func rowsTouching() {
        var random = SeededGenerator(seed: 47)
        for grid in Self.grids {
            let size = grid.contentSize
            for _ in 0..<200 {
                let rect = CGRect(
                    x: CGFloat(Int.random(in: -60...Int(size.width) + 60, using: &random)),
                    y: CGFloat(Int.random(in: -60...Int(size.height) + 60, using: &random)),
                    width: CGFloat(Int.random(in: 0...300, using: &random)),
                    height: CGFloat(Int.random(in: 0...300, using: &random))
                )
                let expected = (0..<grid.rowCount).filter { row in
                    let frame = grid.frame(ofRow: row)
                    return frame.minX < rect.maxX && frame.maxX > rect.minX
                        && frame.minY < rect.maxY && frame.maxY > rect.minY
                }
                #expect(Array(grid.rows(touching: rect)) == expected, "\(rect) in \(grid)")
            }
        }
    }

    @Test("the space between tiles covers nothing, and a rectangle with no end covers everything")
    func gapsAndInfinity() {
        let grid = Self.grid(rows: 7)
        #expect(grid.rows(touching: CGRect(x: 105, y: 0, width: 10, height: 390)).isEmpty)
        #expect(grid.rows(touching: CGRect(x: 0, y: 125, width: 330, height: 10)).isEmpty)
        #expect(grid.rows(touching: .infinite) == IndexSet(0..<7))
        #expect(grid.rows(touching: .null).isEmpty)
    }

    @Test("a point is on the tile drawn there, or on none")
    func rowAtPoint() {
        for grid in Self.grids {
            for x in stride(from: -5, through: grid.width + 5, by: 7) {
                for y in stride(from: -5, through: grid.contentSize.height + 5, by: 11) {
                    let point = CGPoint(x: x, y: y)
                    let expected = (0..<grid.rowCount).first { grid.frame(ofRow: $0).contains(point) }
                    // Past the right edge of a pane narrower than its tile there is nothing to press.
                    #expect(
                        grid.row(at: point) == (x < grid.width ? expected : nil),
                        "\(point) in \(grid)"
                    )
                }
            }
        }
    }

    // MARK: - Keys

    @Test("← and → go one row and on to the next line, ↑ and ↓ one line in the same column")
    func arrows() {
        let grid = Self.grid(rows: 9)
        #expect(grid.row(.right, from: 2) == 3)
        #expect(grid.row(.left, from: 3) == 2)
        #expect(grid.row(.down, from: 1) == 4)
        #expect(grid.row(.up, from: 7) == 4)
    }

    @Test("at the ends the cursor stays where it is")
    func arrowsAtTheEnds() {
        let grid = Self.grid(rows: 9)
        #expect(grid.row(.left, from: 0) == 0)
        #expect(grid.row(.right, from: 8) == 8)
        #expect(grid.row(.up, from: 2) == 2)
        #expect(grid.row(.down, from: 6) == 6)
    }

    @Test("↓ over a short last line goes to its last tile, and stays once on it")
    func shortLastLine() {
        let grid = Self.grid(rows: 7)
        #expect(grid.row(.down, from: 3) == 6)
        #expect(grid.row(.down, from: 5) == 6)
        #expect(grid.row(.down, from: 6) == 6)
    }

    @Test("from no row an arrow goes to the first, and with no rows nowhere")
    func arrowsWithoutACursor() {
        for move in GridGeometry.Move.allCases {
            #expect(Self.grid(rows: 7).row(move, from: -1) == 0)
            #expect(Self.grid(rows: 7).row(move, from: 7) == 0)
            #expect(Self.grid(rows: 0).row(move, from: 0) == nil)
        }
    }

    @Test("a page is the whole lines on screen less one, and never less than a line")
    func pages() {
        let grid = Self.grid(rows: 100)
        #expect(grid.pageStep(height: 520) == 9)
        #expect(grid.pageStep(height: 649) == 9)
        #expect(grid.pageStep(height: 260) == 3)
        #expect(grid.pageStep(height: 80) == 3)
        #expect(grid.pageStep(height: .infinity) == 99)
    }

    // MARK: - Scrolling

    @Test("a new width keeps a row where it was on screen")
    func aNewWidthKeepsTheRow() {
        let wide = Self.grid(rows: 3000, width: 770)
        let narrow = Self.grid(rows: 3000, width: 660)
        #expect(wide.columns == 7)
        #expect(narrow.columns == 6)
        // Row 1500 is on line 214 of the wide grid, 40 points down the screen, and on line 250 of the
        // narrow one.
        let scrolled = wide.frame(ofRow: 1500).minY - 40
        let offset = narrow.offset(keeping: 1500, from: wide, scrolledTo: scrolled, height: 600)
        #expect(narrow.frame(ofRow: 1500).minY - offset == 40)
        #expect(offset - scrolled == CGFloat(36 * 130))
        // And back again.
        #expect(
            wide.offset(keeping: 1500, from: narrow, scrolledTo: offset, height: 600) == scrolled
        )
    }

    @Test("a width with the same columns scrolls nowhere")
    func theSameColumnsStayPut() {
        let old = Self.grid(rows: 3000, width: 660)
        let new = Self.grid(rows: 3000, width: 700)
        #expect(old.columns == new.columns)
        #expect(new.offset(keeping: 1500, from: old, scrolledTo: 1234, height: 600) == 1234)
    }

    @Test("near either end the grid stops at its own edge")
    func theEndsHold() {
        let wide = Self.grid(rows: 70, width: 770)
        let narrow = Self.grid(rows: 70, width: 110)
        // The last line of ten, at the bottom of a 600-point view.
        let end = wide.contentSize.height - 600
        #expect(
            wide.offset(keeping: 69, from: narrow, scrolledTo: 69 * 130 - 40, height: 600) == end
        )
        // The first line, scrolled so far that the new grid would have to start above its top.
        #expect(narrow.offset(keeping: 0, from: wide, scrolledTo: -30, height: 600) == 0)
        // Everything fits, so there is nothing to scroll.
        #expect(
            Self.grid(rows: 3).offset(keeping: 2, from: narrow, scrolledTo: 260, height: 600) == 0
        )
    }

    // MARK: - Another size of tile

    /// The same rows in tiles twice as large, 200 × 240, so that a line takes 250.
    private static func large(rows: Int, width: CGFloat = 660) -> GridGeometry {
        GridGeometry(
            rowCount: rows, width: width, tile: CGSize(width: 200, height: 240), spacing: 10
        )
    }

    @Test("larger tiles keep a row's top where it was on screen, and smaller ones after them")
    func aNewSizeKeepsTheRow() {
        let small = Self.grid(rows: 3000, width: 660)
        let large = Self.large(rows: 3000)
        let scrolled = small.frame(ofRow: 1500).minY - 40
        let offset = large.offset(keeping: 1500, from: small, scrolledTo: scrolled, height: 600)
        #expect(large.frame(ofRow: 1500).minY - offset == 40)
        #expect(
            small.offset(keeping: 1500, from: large, scrolledTo: offset, height: 600) == scrolled
        )
    }

    @Test("a tile wholly on screen stays so when it grows, up to one as tall as the pane")
    func aGrownTileStaysOnScreen() {
        let small = Self.grid(rows: 3000, width: 660)
        let large = Self.large(rows: 3000)
        // At the very bottom of a 600-point pane, where the grown tile has room for half of itself.
        let scrolled = small.frame(ofRow: 1500).minY - 480
        let offset = large.offset(keeping: 1500, from: small, scrolledTo: scrolled, height: 600)
        #expect(large.frame(ofRow: 1500).minY - offset == 360)
        // In a pane with less room than one tile, its top is what is seen.
        let shallow = large.offset(
            keeping: 1500, from: small, scrolledTo: small.frame(ofRow: 1500).minY - 60, height: 200
        )
        #expect(large.frame(ofRow: 1500).minY == shallow)
        // One that was cut off at the bottom already is not brought in.
        let cutOff = large.offset(
            keeping: 1500, from: small, scrolledTo: small.frame(ofRow: 1500).minY - 540, height: 600
        )
        #expect(large.frame(ofRow: 1500).minY - cutOff == 540)
    }

    @Test("a line cut off at the top keeps the same share of itself cut off")
    func aCutOffLineKeepsItsShare() {
        let small = Self.grid(rows: 3000, width: 660)
        let large = Self.large(rows: 3000)
        let scrolled = small.frame(ofRow: 1500).minY + 90
        let offset = large.offset(keeping: 1500, from: small, scrolledTo: scrolled, height: 600)
        #expect(offset - large.frame(ofRow: 1500).minY == 180)
        #expect(
            small.offset(keeping: 1500, from: large, scrolledTo: offset, height: 600) == scrolled
        )
    }
}
