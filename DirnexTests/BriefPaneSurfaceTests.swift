import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// The grid's view as Brief view (PLAN.md §M47 Slice 8): what turns with it. The arithmetic is
/// `BriefGeometryTests`, and what is the same in both shapes the grid's own suites.
@MainActor
@Suite("Brief view as a pane's surface")
struct BriefPaneSurfaceTests {
    /// 18 rows of 22 points fit in the fixture's 400, and three columns of 143 in its 468.
    private static let metrics = BriefMetrics(density: .regular, longestName: 74)
    private static let column: CGFloat = 143

    private func fixture(rows: Int = 100, cursor: Int = 0) -> GridFixture {
        GridFixture(rows: rows, cursor: cursor, focused: true, brief: Self.metrics)
    }

    private func offset(_ fixture: GridFixture) -> CGFloat {
        fixture.scrollView.contentView.bounds.minX
    }

    /// Whether a whole column is at the left, `width` wide.
    private func isOnAColumn(_ fixture: GridFixture, width: CGFloat = column) -> Bool {
        offset(fixture).truncatingRemainder(dividingBy: width) == 0
    }

    private func isOnScreen(_ row: Int, in fixture: GridFixture) -> Bool {
        fixture.grid.visibleRect.contains(fixture.grid.rect(ofRow: row))
    }

    private func press(_ code: UInt16, in fixture: GridFixture) throws {
        let characters: [UInt16: String] = [
            115: "\u{F729}", 119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}",
            123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}"
        ]
        fixture.grid.keyDown(with: try PaneKeysTests.Press(
            name: "", code: code, characters: try #require(characters[code]),
            flags: [.function, .numericPad], calls: []
        ).event)
        fixture.layOut()
    }

    // MARK: - On screen

    @Test("the rows go down and then across, and the view is as wide as all of them")
    func places() throws {
        let fixture = fixture()
        let grid = fixture.grid
        #expect(grid.rect(ofRow: 1).minY == grid.rect(ofRow: 0).maxY)
        #expect(grid.rect(ofRow: 18).minX == grid.rect(ofRow: 0).minX + Self.column)
        #expect(grid.rect(ofRow: 18).minY == grid.rect(ofRow: 0).minY)
        #expect(grid.frame.width >= 6 * Self.column)
        #expect(grid.frame.height == GridFixture.size.height)
        for row in [0, 17, 18, 53] {
            let tile = try #require(grid.tile(atRow: row))
            #expect(tile.frame == grid.rect(ofRow: row))
            #expect(tile.briefDensity == .regular)
        }
        #expect(grid.tile(atRow: 99) == nil)
        #expect(grid.iconSize == 16)
        #expect(grid.previewFrame(ofRow: 3) == grid.rect(ofRow: 3))
    }

    /// From row 20 of 100, the third of the second column.
    @Test("↑ and ↓ go by a row, ← and → by a column, and Home and End to the ends", arguments: [
        123: 2, 124: 38, 126: 19, 125: 21, 115: 0, 119: 99
    ] as [UInt16: Int])
    func moves(code: UInt16, row: Int) throws {
        let fixture = fixture(cursor: 20)
        try press(code, in: fixture)
        #expect(fixture.grid.cursorRow == row)
        #expect(isOnScreen(row, in: fixture))
        #expect(isOnAColumn(fixture))
    }

    @Test("a page is the columns on screen less one")
    func pages() throws {
        let fixture = fixture()
        #expect(fixture.grid.pageStep == 36)
        try press(121, in: fixture)
        #expect(fixture.grid.cursorRow == 36)
        try press(121, in: fixture)
        #expect(fixture.grid.cursorRow == 72)
        #expect(isOnScreen(72, in: fixture))
        #expect(isOnAColumn(fixture))
        try press(116, in: fixture)
        #expect(fixture.grid.cursorRow == 36)
    }

    @Test("the pane scrolls by whole columns, and only when the cursor's is not on it")
    func wholeColumns() throws {
        let fixture = fixture()
        var offsets: [CGFloat] = []
        for _ in 0..<5 {
            try press(124, in: fixture)
            offsets.append(offset(fixture) / Self.column)
        }
        #expect(fixture.grid.cursorRow == 90)
        #expect(offsets == [0, 0, 1, 2, 3])
        for _ in 0..<5 {
            try press(123, in: fixture)
            offsets.append(offset(fixture) / Self.column)
        }
        #expect(offsets.suffix(5) == [3, 3, 2, 1, 0])
    }

    /// AppKit makes the view a whole number of points wide, upwards, and half a point was enough for a bar.
    @Test("a pane half a point wider than a whole number has no scroll bar when all of it fits")
    func halfAPoint() {
        for (rows, fits) in [(30, true), (300, false)] {
            let fixture = fixture(rows: rows)
            fixture.scrollView.scrollerStyle = .legacy
            fixture.scrollView.autohidesScrollers = true
            for size in [NSSize(width: 468.5, height: 400), NSSize(width: 468, height: 400.5)] {
                fixture.scrollView.setFrameSize(size)
                fixture.layOut()
                let clip = fixture.scrollView.contentView.bounds
                #expect(fixture.scrollView.horizontalScroller?.isHidden == fits, "\(size)")
                #expect((fixture.grid.frame.width <= clip.width) == fits, "\(size)")
                #expect(fixture.grid.frame.height <= clip.height, "\(size)")
            }
        }
    }

    @Test("a click leaves the pane where it is, though the column is cut off")
    func clicks() throws {
        let fixture = fixture()
        #expect(!isOnScreen(56, in: fixture))
        let point = NSPoint(
            x: fixture.grid.rect(ofRow: 56).minX + 5, y: fixture.grid.rect(ofRow: 56).midY
        )
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, at: point))
        #expect(fixture.grid.cursorRow == 56)
        #expect(offset(fixture) == 0)
    }

    // MARK: - Another folder, height or name

    @Test("a longer folder can be scrolled to its end at once, and a short one starts at the left")
    func reloading() {
        let fixture = fixture()
        fixture.rows = 5000
        fixture.grid.reloadRows()
        fixture.grid.placeCursor(onRow: 4999)
        fixture.grid.scrollRowToVisible(4999)
        #expect(isOnScreen(4999, in: fixture))
        #expect(isOnAColumn(fixture))
        fixture.rows = 3
        fixture.grid.reloadRows()
        fixture.grid.placeCursor(onRow: 0)
        fixture.grid.scrollRowToVisible(0)
        fixture.layOut()
        #expect(offset(fixture) == 0)
        #expect(fixture.grid.tile(atRow: 2)?.frame == fixture.grid.rect(ofRow: 2))
    }

    @Test("a shorter or a taller pane keeps the cursor's column on screen, at a whole one")
    func heights() {
        let fixture = fixture(rows: 1000, cursor: 500)
        for height in [200, 90, 401, 640] as [CGFloat] {
            fixture.scrollView.setFrameSize(NSSize(width: 468, height: height))
            fixture.layOut()
            #expect(fixture.grid.geometry.rowsPerLine == Int(height / 22))
            #expect(fixture.grid.frame.height == height)
            #expect(isOnScreen(500, in: fixture), "\(height)")
            #expect(isOnAColumn(fixture), "\(height)")
            #expect(fixture.grid.tile(atRow: 500)?.frame == fixture.grid.rect(ofRow: 500))
        }
    }

    /// The new file moves the ones after it by a row, and its name every column.
    @Test("a file with the longest name so far leaves the pane at the same place", arguments: [0, 1])
    func aLongerName(added: Int) {
        let fixture = fixture(rows: 1000, cursor: 500)
        let onScreen = fixture.grid.rect(ofRow: 500).minX - offset(fixture)
        fixture.brief?.longestName = 134
        fixture.rows += added
        fixture.grid.reloadRows()
        fixture.grid.placeCursor(onRow: 500 + added)
        fixture.layOut()
        #expect(isOnScreen(500 + added, in: fixture))
        #expect(isOnAColumn(fixture, width: Self.column + 60))
        #expect(offset(fixture) > 500 / 18 * Self.column - onScreen)
    }

    @Test("another row height draws every row at it, icon and all")
    func rowHeights() throws {
        let fixture = fixture(rows: 1000, cursor: 500)
        for density in RowDensity.allCases.reversed() {
            fixture.brief = BriefMetrics(density: density, longestName: 100)
            fixture.grid.reloadRows()
            fixture.grid.placeCursor(onRow: 500)
            fixture.layOut()
            #expect(fixture.grid.iconSize == density.iconSize)
            #expect(isOnScreen(500, in: fixture))
            for row in fixture.grid.visibleRows {
                let tile = try #require(fixture.grid.tile(atRow: row))
                #expect(tile.frame.height == density.rowHeight)
                #expect(tile.pictureView.frame.width == density.iconSize)
            }
        }
    }

    @Test("the same view is a grid again and back, each from its start and scrolling its own way")
    func bothShapes() throws {
        let fixture = fixture(cursor: 99)
        #expect(offset(fixture) > 0)
        for brief in [nil, Self.metrics, nil] {
            fixture.brief = brief
            fixture.grid.reloadRows()
            fixture.grid.placeCursor(onRow: 0)
            fixture.layOut()
            #expect(fixture.scrollView.contentView.bounds.origin == .zero)
            let last = fixture.grid.rect(ofRow: 99)
            #expect((last.minX > 468) == (brief != nil))
            #expect((last.minY > 400) == (brief == nil))
            for row in 0..<4 {
                let tile = try #require(fixture.grid.tile(atRow: row))
                #expect(tile.frame == fixture.grid.rect(ofRow: row))
                #expect(tile.briefDensity == brief?.density)
            }
            fixture.grid.scrollRowToVisible(99)
            #expect(isOnScreen(99, in: fixture))
        }
    }
}

// MARK: - The mouse

extension BriefPaneSurfaceTests {
    private func wheel(
        down: Int32 = 0, right: Int32 = 0, _ unit: CGScrollEventUnit
    ) throws -> NSEvent {
        try SidewaysScrollTests.event(down: down, right: right, unit)
    }

    @Test("a wheel's notch scrolls one column, from between two to the next whole one")
    func notches() throws {
        let fixture = fixture()
        func turn(_ down: Int32) throws -> CGFloat {
            fixture.grid.scrollWheel(with: try wheel(down: down, .line))
            return offset(fixture) / Self.column
        }
        #expect(try turn(1) == 1)
        // However hard it is turned.
        #expect(try turn(7) == 2)
        #expect(try turn(-1) == 1)
        fixture.scrollView.contentView.scroll(to: NSPoint(x: 200, y: 0))
        #expect(try turn(1) == 2)
        fixture.scrollView.contentView.scroll(to: NSPoint(x: 200, y: 0))
        #expect(try turn(-1) == 1)
        for _ in 0..<9 { _ = try turn(1) }
        #expect(try turn(1) == 3)
        for _ in 0..<9 { _ = try turn(-1) }
        #expect(offset(fixture) == 0)
    }

    @Test("a swipe up or down goes sideways point for point, and stops at the ends")
    func swipes() throws {
        let fixture = fixture()
        fixture.grid.scrollWheel(with: try wheel(down: 40, right: 3, .pixel))
        #expect(offset(fixture) == 40)
        fixture.grid.scrollWheel(with: try wheel(down: -15, .pixel))
        #expect(offset(fixture) == 25)
        fixture.grid.scrollWheel(with: try wheel(down: -90, .pixel))
        #expect(offset(fixture) == 0)
        for _ in 0..<20 { fixture.grid.scrollWheel(with: try wheel(down: 90, .pixel)) }
        #expect(offset(fixture) == fixture.grid.frame.width - 468)
        #expect(fixture.scrollView.contentView.bounds.minY == 0)
    }

    @Test("a swipe that begins with the fingers at rest scrolls, and goes on by its momentum")
    func swipeFromRest() throws {
        typealias Scroll = SidewaysScrollTests
        let fixture = fixture()
        for (event, offset) in [
            (try Scroll.event(.pixel, phase: .mayBegin), 0),
            (try Scroll.event(.pixel, phase: .began), 0),
            (try Scroll.event(down: 30, .pixel, phase: .changed), 30),
            // The hand drifts, and the swipe is still the one it was.
            (try Scroll.event(down: 4, right: 9, .pixel, phase: .changed), 34),
            (try Scroll.event(.pixel, phase: .ended), 34),
            (try Scroll.event(down: 20, .pixel, momentum: .began), 54),
            (try Scroll.event(down: 10, .pixel, momentum: .changed), 64),
            (try Scroll.event(.pixel, momentum: .ended), 64)
        ] as [(NSEvent, CGFloat)] {
            fixture.grid.scrollWheel(with: event)
            #expect(self.offset(fixture) == offset)
        }
    }

    @Test("the wheel over a grid is AppKit's")
    func theGridsWheel() throws {
        let fixture = GridFixture()
        fixture.grid.scrollWheel(with: try wheel(down: 40, .pixel))
        #expect(offset(fixture) == 0)
    }

    @Test("a drag scrolls the pane near its left and right edges, and not its top and bottom")
    func scrollsUnderADrag() {
        let fixture = fixture()
        func scroll(x: CGFloat, y: CGFloat = 200) -> CGFloat {
            let before = offset(fixture)
            fixture.grid.scrollUnderDrag(at: NSPoint(x: before + x, y: y), after: 0.05)
            return offset(fixture) - before
        }
        #expect(scroll(x: 200, y: 399) == 0)
        #expect(scroll(x: 200, y: 1) == 0)
        #expect(scroll(x: 5) == 0)
        let slow = scroll(x: 450)
        let fast = scroll(x: 467)
        #expect(slow > 0)
        #expect(fast > slow)
        #expect(scroll(x: 1) < 0)
        for _ in 0..<40 { _ = scroll(x: 467) }
        #expect(offset(fixture) == fixture.grid.frame.width - 468)
    }

    @Test("a rectangle begins between two columns, and covers the rows it reaches in each")
    func rectangles() throws {
        let fixture = fixture()
        let grid = fixture.grid
        let gap = NSPoint(x: grid.rect(ofRow: 0).maxX + 4, y: grid.rect(ofRow: 2).midY)
        #expect(fixture.grid.geometry.row(at: gap) == nil)
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, at: gap))
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, onRow: 40))
        #expect(fixture.recorder.rectangles == [
            .began(flipping: false), .covers([20, 21, 22, 38, 39, 40])
        ])
        // Past the right edge it goes on, and scrolls.
        let past = NSPoint(x: grid.visibleRect.maxX + 40, y: grid.rect(ofRow: 40).midY)
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: past))
        #expect(offset(fixture) > 0)
        #expect(fixture.scrollView.contentView.bounds.minY == 0)
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 40))
        #expect(fixture.recorder.rectangles.last == .ended)
    }

    @Test("a row is dragged by any part of it, and `..` is not")
    func drags() throws {
        for row in [0, 4] {
            let fixture = fixture()
            let press = try fixture.mouse(.leftMouseDown, onRow: row)
            fixture.grid.mouseDown(with: press)
            fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, onRow: row + 3))
            #expect(fixture.drags.count == (row == 0 ? 0 : 1))
            #expect(fixture.recorder.rectangles.isEmpty)
        }
    }

    // MARK: - F2

    private func open(_ row: Int, in fixture: GridFixture) throws -> (GridNameField, NSTextView) {
        fixture.renaming = row
        fixture.grid.reloadRow(row)
        fixture.grid.scrollRowToVisible(row)
        let field = try #require(
            fixture.grid.nameField(atRow: row, makeIfNecessary: true) as? GridNameField
        )
        try #require(fixture.window.makeFirstResponder(field))
        return (field, try #require(field.currentEditor() as? NSTextView))
    }

    @Test("a name is typed on one line over its own, which grows to the right as it is typed")
    func renaming() throws {
        let fixture = fixture(cursor: 4)
        let (field, editor) = try open(4, in: fixture)
        let row = fixture.grid.rect(ofRow: 4)
        let label = try #require(fixture.grid.tile(atRow: 4)?.nameLabel)
        let name = fixture.grid.convert(label.bounds, from: label)
        let short = field.frame
        #expect(abs(short.minX - name.minX) <= 2)
        #expect(short.maxX == row.maxX)
        #expect(abs(short.midY - row.midY) <= 1)
        #expect(field.cell?.wraps == false)
        #expect(field.cell?.isScrollable == true)
        #expect(field.alignment == label.alignment)
        editor.insertText(
            String(repeating: "word ", count: 12),
            replacementRange: editor.selectedRange()
        )
        #expect(field.frame.width > row.width)
        #expect(field.frame.height == short.height)
        #expect(field.frame.minX == short.minX)
        editor.insertText(
            String(repeating: "word ", count: 400),
            replacementRange: editor.selectedRange()
        )
        #expect(field.frame.maxX <= fixture.grid.bounds.maxX)
        editor.insertText("after", replacementRange: NSRange(
            location: 0, length: (editor.string as NSString).length
        ))
        #expect(field.frame == short)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(fixture.typed == ["after"])
    }

    @Test("the first and the last row of a column have the whole field on screen")
    func renamingAtTheEdges() throws {
        for height in [396, 400] as [CGFloat] {
            for row in [18, 35] {
                let fixture = fixture(cursor: row)
                fixture.scrollView.setFrameSize(NSSize(width: 468, height: height))
                fixture.layOut()
                let (field, _) = try open(row, in: fixture)
                #expect(field.frame.minY >= 0)
                #expect(field.frame.maxY <= height)
            }
        }
    }
}
