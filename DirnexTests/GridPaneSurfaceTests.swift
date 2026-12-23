import AppKit
import Testing

@testable import Dirnex

/// What the grid answers when its pane asks it as a `PaneSurface`, and what it keeps through a reload and
/// another width (PLAN.md §M47 Slice 4). Where the tiles go is `GridGeometryTests`.
@MainActor
@Suite("The grid as a pane's surface")
struct GridPaneSurfaceTests {
    // MARK: - Rows and tiles

    @Test("the rows on screen have their tile's views, and the others none until one is asked for")
    func rowsOnScreen() throws {
        let fixture = GridFixture()
        #expect(fixture.grid.visibleRows == 0..<9)
        #expect(fixture.grid.nameField(atRow: 4, makeIfNecessary: false)?.stringValue == "name 4")
        #expect(fixture.grid.iconView(atRow: 4) != nil)
        #expect(fixture.grid.iconView(atRow: 90) == nil)
        #expect(fixture.grid.nameField(atRow: 90, makeIfNecessary: false) == nil)
        #expect(fixture.grid.nameField(atRow: 90, makeIfNecessary: true)?.stringValue == "name 90")
        for row in [-1, 100] {
            #expect(fixture.grid.nameField(atRow: row, makeIfNecessary: true) == nil)
            #expect(fixture.grid.rect(ofRow: row).isEmpty)
        }
    }

    @Test("one row asked for again is filled in where it is, and the cursor stays")
    func reloadingOneRow() throws {
        let fixture = GridFixture(cursor: 2)
        let tile = try #require(fixture.grid.tile(atRow: 4))
        fixture.names[4] = "renamed"
        for row in [4, 90, 100, -1] { fixture.grid.reloadRow(row) }
        #expect(fixture.filled == [4])
        #expect(fixture.grid.tile(atRow: 4) === tile)
        #expect(tile.nameLabel.stringValue == "renamed")
        #expect(fixture.grid.cursorRow == 2)
    }

    @Test("a reload drops the cursor, and a longer folder can be scrolled to its end at once")
    func reloading() {
        let fixture = GridFixture(rows: 6, cursor: 3)
        fixture.rows = 5000
        fixture.grid.reloadRows()
        #expect(fixture.grid.cursorRow == -1)
        fixture.grid.placeCursor(onRow: 4900)
        fixture.grid.scrollRowToVisible(4900)
        fixture.layOut()
        #expect(fixture.grid.visibleRows.contains(4900))
        #expect(fixture.grid.tile(atRow: 4900)?.cursor == .unfocused)
        // Only what is on screen is made, or near it.
        #expect(fixture.filled.count < 60)
    }

    @Test("the cursor is on one tile, in color with the keyboard and in gray without")
    func drawingTheCursor() throws {
        let fixture = GridFixture()
        let window = fixture.window
        func looks() -> [Int: FileTileView.Cursor] {
            Dictionary(uniqueKeysWithValues: (0..<9).compactMap { row in
                fixture.grid.tile(atRow: row).map { (row, $0.cursor) }
            }.filter { $0.1 != .none })
        }
        #expect(looks() == [0: .unfocused])
        try #require(window.makeFirstResponder(fixture.grid))
        #expect(looks() == [0: .focused])
        fixture.grid.placeCursor(onRow: 5)
        #expect(looks() == [5: .focused])
        window.isKey = false
        #expect(looks() == [5: .unfocused])
        window.isKey = true
        #expect(looks() == [5: .focused])
        window.makeFirstResponder(nil)
        #expect(looks() == [5: .unfocused])
        #expect(fixture.grid.accessibilitySelectedChildren()?.count == 1)
        fixture.grid.placeCursor(onRow: nil)
        #expect(looks().isEmpty)
        #expect(fixture.grid.accessibilitySelectedChildren()?.isEmpty == true)
    }

    // MARK: - Another width

    @Test("a pane made narrower or wider keeps the cursor's line where it was on screen")
    func anotherWidth() {
        let fixture = GridFixture(rows: 3000, cursor: 1500)
        let before = fixture.offsetOnScreen(ofRow: 1500)
        #expect(fixture.grid.geometry.rowsPerLine == 3)
        for (width, columns) in [(320, 2), (780, 5), (468, 3)] as [(CGFloat, Int)] {
            fixture.resize(toWidth: width)
            #expect(fixture.grid.geometry.rowsPerLine == columns)
            #expect(fixture.offsetOnScreen(ofRow: 1500) == before)
            #expect(fixture.grid.tile(atRow: 1500)?.frame == fixture.grid.rect(ofRow: 1500))
            #expect(fixture.grid.frame.width == width)
        }
    }

    /// The pane is narrow already when its tiles move, and the cursor's was in the part cut off.
    @Test("so does one made too narrow for the column the cursor was in")
    func narrowerThanTheCursor() {
        let fixture = GridFixture(cursor: 50)
        let before = fixture.offsetOnScreen(ofRow: 50)
        #expect(before > 0)
        fixture.resize(toWidth: 300)
        #expect(fixture.grid.geometry.rowsPerLine == 1)
        #expect(fixture.offsetOnScreen(ofRow: 50) == before)
    }

    @Test("with the cursor scrolled out of view, the first line on screen is what stays")
    func anotherWidthAwayFromTheCursor() {
        let fixture = GridFixture(rows: 3000, cursor: 0)
        fixture.grid.scrollRowToVisible(1500)
        fixture.layOut()
        let first = fixture.grid.visibleRows.lowerBound
        let before = fixture.offsetOnScreen(ofRow: first)
        fixture.resize(toWidth: 320)
        #expect(fixture.offsetOnScreen(ofRow: first) == before)
    }

    /// Nine tiles in three columns fill 564 points, and beside a bar there is room for two columns.
    /// Either is right at 564 and over, so what counts is that the grid fills what the bar leaves.
    @Test("beside a scroll bar that takes room, the grid fills what is left")
    func scrollBarsThatTakeRoom() {
        let fixture = GridFixture(rows: 9)
        fixture.scrollView.scrollerStyle = .legacy
        fixture.scrollView.autohidesScrollers = true
        for height in [560, 564, 570, 560] as [CGFloat] {
            fixture.scrollView.setFrameSize(NSSize(width: 460, height: height))
            fixture.layOut()
            let clip = fixture.scrollView.contentView.bounds
            #expect(fixture.grid.frame.width == clip.width)
            #expect(clip.width == 460 || fixture.grid.frame.height > clip.height)
        }
    }

    // MARK: - A long name

    @Test("a name of more than two lines floats whole, over itself and no wider")
    func longNames() throws {
        let fixture = GridFixture()
        fixture.names = [0: String(repeating: "a long name ", count: 8), 1: "IMG_0001.jpg"]
        fixture.grid.reloadRow(0)
        fixture.grid.reloadRow(1)
        fixture.layOut()
        func found(_ row: Int) throws -> NSTextField? {
            let label = try #require(fixture.grid.nameField(atRow: row, makeIfNecessary: false))
            let middle = label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: nil)
            return HoverExpansion.truncatedLabel(
                at: fixture.window.convertPoint(toScreen: middle), in: fixture.window
            )
        }
        let long = try #require(try found(0))
        #expect(long === fixture.grid.nameField(atRow: 0, makeIfNecessary: false))
        #expect(try found(1) == nil)

        let frame = try #require(long.cell).expansionFrame(withFrame: long.bounds, in: long)
        #expect(frame.width == long.bounds.width + 2 * ExpandingLabelCell.padding.width)
        #expect(frame.minY == -ExpandingLabelCell.padding.height)
        #expect(frame.height > 3 * GridMetrics.nameHeight / 2)
        #expect(ExpansionPanel.snapshot(of: long).wraps)

        // And from the keyboard, on a held ⌘.
        fixture.grid.placeCursor(onRow: 0)
        #expect(CursorNamePeek.cursorNameLabel(in: fixture.grid) === long)
    }
}
