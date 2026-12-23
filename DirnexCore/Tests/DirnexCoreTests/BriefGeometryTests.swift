import Foundation
import Testing

@testable import DirnexCore

/// Where Brief view's rows go, where the arrows lead in it, and how it is scrolled (PLAN.md §M47
/// Slice 8). It is the grid turned on its side, so what is held here is that the turn is a true one, and
/// the scrolling by whole columns, which is its own.
@Suite("Brief geometry")
struct BriefGeometryTests {
    /// Rows of 92 × 20 with 8 between the columns, so a column takes 100 points of the width.
    private static func brief(
        rows: Int, width: CGFloat = 330, height: CGFloat = 90, row: CGFloat = 92
    ) -> BriefGeometry {
        BriefGeometry(
            rowCount: rows, viewport: CGSize(width: width, height: height),
            row: CGSize(width: row, height: 20), gap: 8
        )
    }

    /// Panes narrower than a column and wider, lower than a row and higher, empty and with a short last
    /// column.
    private static let shapes: [BriefGeometry] = [40, 100, 330, 400].flatMap { width in
        [10, 20, 90, 200].flatMap { height in
            [0, 1, 4, 5, 23, 24].map { brief(rows: $0, width: width, height: height) }
        }
    }

    // MARK: - Layout

    @Test("rows fill a column from the top, and columns go right")
    func readingOrder() {
        let brief = Self.brief(rows: 9)
        #expect(brief.rowsPerLine == 4)
        #expect(brief.columnCount == 3)
        #expect(brief.tile == CGSize(width: 92, height: 20))
        #expect(brief.contentSize == CGSize(width: 330, height: 90))
        #expect(brief.frame(ofRow: 0) == CGRect(x: 4, y: 0, width: 92, height: 20))
        // The rows of a column touch, as a list's do.
        #expect(brief.frame(ofRow: 1) == CGRect(x: 4, y: 20, width: 92, height: 20))
        #expect(brief.frame(ofRow: 4) == CGRect(x: 104, y: 0, width: 92, height: 20))
        #expect(brief.frame(ofRow: 8) == CGRect(x: 204, y: 0, width: 92, height: 20))
        #expect(brief.frame(ofRow: 9) == .zero)
        #expect(brief.frame(ofRow: -1) == .zero)
    }

    @Test("as many rows as fit wholly, and one where none does", arguments: [
        (height: 10.0, rows: 1), (20, 1), (39, 1), (40, 2), (99, 4), (100, 5), (0, 1)
    ])
    func rowsFit(height: Double, rows: Int) {
        #expect(Self.brief(rows: 50, height: height).rowsPerLine == rows)
    }

    @Test("a rectangle covers exactly the rows it reaches into, and a point is on the row there")
    func whatIsCovered() {
        var random = SeededGenerator(seed: 48)
        for brief in Self.shapes {
            let frames = (0..<brief.rowCount).map(brief.frame(ofRow:))
            for _ in 0..<100 {
                let rect = CGRect(
                    x: CGFloat(Int.random(in: -30...650, using: &random)),
                    y: CGFloat(Int.random(in: -30...230, using: &random)),
                    width: CGFloat(Int.random(in: 1...300, using: &random)),
                    height: CGFloat(Int.random(in: 1...90, using: &random))
                )
                let expected = frames.indices.filter { frames[$0].intersects(rect) }
                #expect(Array(brief.rows(touching: rect)) == expected, "\(rect) in \(brief)")
                let point = rect.origin
                #expect(
                    brief.row(at: point) == frames.firstIndex { $0.contains(point) },
                    "\(point) in \(brief)"
                )
            }
            #expect(brief.rows(touching: .infinite) == IndexSet(0..<brief.rowCount))
            #expect(brief.rows(touching: .null).isEmpty)
        }
    }

    // MARK: - Keys

    @Test("↑ and ↓ go one row and on into the next column, ← and → one column at the same height")
    func arrows() {
        let brief = Self.brief(rows: 12)
        #expect(brief.row(.down, from: 3) == 4)
        #expect(brief.row(.up, from: 4) == 3)
        #expect(brief.row(.right, from: 1) == 5)
        #expect(brief.row(.left, from: 9) == 5)
        // At the ends the cursor stays.
        #expect(brief.row(.up, from: 0) == 0)
        #expect(brief.row(.down, from: 11) == 11)
        #expect(brief.row(.left, from: 2) == 2)
        #expect(brief.row(.right, from: 9) == 9)
        #expect(Self.brief(rows: 0).row(.down, from: 0) == nil)
        #expect(brief.row(.down, from: -1) == 0)
    }

    @Test("→ beside a short last column goes to its last row")
    func shortLastColumn() {
        #expect(Self.brief(rows: 9).row(.right, from: 7) == 8)
        #expect(Self.brief(rows: 9).row(.right, from: 8) == 8)
    }

    @Test("a page is the whole columns on screen less one, and never less than a column")
    func pages() {
        let brief = Self.brief(rows: 100)
        #expect(brief.pageStep(in: CGSize(width: 330, height: 90)) == 8)
        #expect(brief.pageStep(in: CGSize(width: 299, height: 90)) == 4)
        #expect(brief.pageStep(in: CGSize(width: 50, height: 90)) == 4)
    }

    // MARK: - Scrolling

    private static func visible(_ brief: BriefGeometry, at offset: CGFloat) -> CGRect {
        CGRect(origin: CGPoint(x: offset, y: 0), size: brief.viewport)
    }

    @Test("a row on screen scrolls nothing, wherever the view was left")
    func onScreenAlready() {
        let brief = Self.brief(rows: 100)
        for offset in [100, 130] as [CGFloat] {
            let visible = Self.visible(brief, at: offset)
            #expect(brief.area(showing: 9, from: visible) == visible)
        }
    }

    @Test("a row off screen brings its column in, with a whole one at the left")
    func offScreen() {
        let brief = Self.brief(rows: 100)
        // Three columns and a bit fit, so the fourth in is reached by leaving the first.
        #expect(brief.area(showing: 13, from: Self.visible(brief, at: 0))
            == CGRect(x: 100, y: 0, width: 330, height: 90))
        #expect(brief.area(showing: 5, from: Self.visible(brief, at: 700)).minX == 100)
        // The last column, which a view stopping at its edge would show beside a cut-off one.
        #expect(brief.area(showing: 99, from: Self.visible(brief, at: 0)).minX == 2200)
        #expect(brief.contentSize.width == 2530)
    }

    @Test(
        "wherever it scrolls from, the row is on screen and the left column whole, in the fewest steps"
    )
    func scrollingToAnyRow() {
        for brief in Self.shapes where brief.rowCount > 0 {
            let pitch: CGFloat = 100
            let furthest = brief.contentSize.width - brief.viewport.width
            for start in stride(from: 0, through: furthest, by: 35) {
                let visible = Self.visible(brief, at: start)
                for row in 0..<brief.rowCount {
                    let frame = brief.frame(ofRow: row)
                    let area = brief.area(showing: row, from: visible)
                    if visible.minX <= frame.minX - 4, visible.maxX >= frame.maxX + 4 {
                        #expect(area == visible)
                        continue
                    }
                    #expect(area.minX.truncatingRemainder(dividingBy: pitch) == 0)
                    #expect(area.minX >= 0 && area.minX <= furthest)
                    #expect(area.minX <= frame.minX)
                    guard brief.viewport.width >= pitch else { continue }
                    #expect(area.maxX >= frame.maxX)
                    // One column less would not have shown it.
                    if area.minX > start {
                        #expect(area.maxX - pitch < frame.maxX + 4)
                    } else {
                        #expect(area.minX + pitch > frame.minX)
                    }
                }
            }
        }
    }

    @Test("the end of the last column can always be scrolled to")
    func theEndIsReached() {
        for brief in Self.shapes where brief.rowCount > 0 {
            #expect(brief.contentSize.width >= brief.frame(ofRow: brief.rowCount - 1).maxX)
            #expect(brief.contentSize.width >= brief.viewport.width)
            #expect(brief.contentSize.height == brief.viewport.height)
        }
    }

    @Test("another height keeps the row's column where it was on screen")
    func anotherHeight() {
        let low = Self.brief(rows: 3000, height: 90)
        let high = Self.brief(rows: 3000, height: 200)
        // Row 1500 is in column 375 of the low one, second on screen, and in column 150 of the high one.
        let visible = Self.visible(low, at: 37_400)
        let moved = high.origin(keeping: 1500, from: low, in: visible)
        #expect(moved == CGPoint(x: 14_900, y: 0))
        #expect(
            low.origin(keeping: 1500, from: high, in: Self.visible(high, at: moved.x)).x == 37_400
        )
    }

    @Test("wider rows keep it on screen, and near either end the view stops at its own edge")
    func widerRows() {
        let narrow = Self.brief(rows: 3000)
        let wide = Self.brief(rows: 3000, row: 192)
        // Third on screen, which in columns twice as wide is past the right edge.
        let kept = wide.origin(keeping: 1500, from: narrow, in: Self.visible(narrow, at: 37_300)).x
        #expect(kept.truncatingRemainder(dividingBy: 200) == 0)
        #expect(kept <= wide.frame(ofRow: 1500).minX)
        #expect(kept + 330 >= wide.frame(ofRow: 1500).maxX)

        let few = Self.brief(rows: 3)
        #expect(few.origin(keeping: 2, from: narrow, in: Self.visible(narrow, at: 500)) == .zero)
        // Cut off at the left, its column is brought in.
        let cut = narrow.origin(keeping: 40, from: narrow, in: Self.visible(narrow, at: 1050))
        #expect(cut.x == 1000)
    }

    @Test("a wheel goes a column at a time, to a whole one from between two, and stops at the ends")
    func wheel() {
        let brief = Self.brief(rows: 100)
        #expect(brief.offset(from: 0, scrollingBy: 1) == 100)
        #expect(brief.offset(from: 100, scrollingBy: -1) == 0)
        #expect(brief.offset(from: 130, scrollingBy: 1) == 200)
        #expect(brief.offset(from: 130, scrollingBy: -1) == 100)
        #expect(brief.offset(from: 100, scrollingBy: 3) == 400)
        #expect(brief.offset(from: 0, scrollingBy: -1) == 0)
        #expect(brief.offset(from: 2200, scrollingBy: 1) == 2200)
        #expect(Self.brief(rows: 3).offset(from: 0, scrollingBy: 1) == 0)
    }

    /// AppKit scrolls to whole pixels and a swipe ends anywhere, so the view is often a little off one.
    @Test(
        "a wheel's notch is not spent on the last fraction of a point",
        arguments: [-0.6, -0.1, 0.1, 0.6]
    )
    func wheelFromAFraction(off: CGFloat) {
        let brief = Self.brief(rows: 100)
        #expect(brief.offset(from: 200 + off, scrollingBy: 1) == 300)
        #expect(brief.offset(from: 200 + off, scrollingBy: -1) == 100)
        #expect(brief.offset(from: off, scrollingBy: 1) == 100)
    }
}
