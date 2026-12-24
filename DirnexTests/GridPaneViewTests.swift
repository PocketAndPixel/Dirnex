import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// What a key and a press do in the grid (PLAN.md §M47 Slice 4). The arithmetic behind the arrows is
/// `GridGeometryTests`, and what the grid answers its pane `GridPaneSurfaceTests`.
@MainActor
@Suite("Keys and presses in the grid")
struct GridPaneViewTests {
    private static func key(_ code: UInt16, _ extra: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let characters: [UInt16: String] = [
            115: "\u{F729}", 119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}",
            123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}"
        ]
        return try PaneKeysTests.Press(
            name: "", code: code, characters: try #require(characters[code]),
            flags: NSEvent.ModifierFlags([.function, .numericPad]).union(extra), calls: []
        ).event
    }

    // MARK: - Keys

    @Test("each key makes the calls it makes in a list", arguments: PaneKeysTests.presses)
    func calls(press: PaneKeysTests.Press) throws {
        let fixture = GridFixture(cursor: 20)
        fixture.grid.keyDown(with: try press.event)
        #expect(fixture.recorder.calls == press.calls)
    }

    /// From row 20 of 100, the last tile of a line of three.
    @Test("an arrow moves by a tile or by a line, and Home and End to the ends", arguments: [
        123: 19, // ←
        124: 21, // →, on to the next line
        126: 17, // ↑
        125: 23, // ↓
        115: 0, // Home
        119: 99 // End
    ] as [UInt16: Int])
    func moves(code: UInt16, row: Int) throws {
        for extra in [[], .shift] as [NSEvent.ModifierFlags] {
            let fixture = GridFixture(cursor: 20)
            fixture.grid.keyDown(with: try Self.key(code, extra))
            #expect(fixture.grid.cursorRow == row)
            fixture.layOut()
            #expect(fixture.grid.visibleRect.contains(fixture.grid.rect(ofRow: row)))
        }
    }

    @Test("a page is the lines on screen less one, whole lines, and stops at the ends")
    func pages() throws {
        let fixture = GridFixture(cursor: 20)
        // Two whole lines of 188 points fit in 400, and one of them stays.
        #expect(fixture.grid.pageStep == 3)
        fixture.grid.keyDown(with: try Self.key(121))
        #expect(fixture.grid.cursorRow == 23)
        fixture.grid.keyDown(with: try Self.key(116))
        #expect(fixture.grid.cursorRow == 20)
        for _ in 0..<40 { fixture.grid.keyDown(with: try Self.key(121)) }
        #expect(fixture.grid.cursorRow == 99)
        for _ in 0..<40 { fixture.grid.keyDown(with: try Self.key(116)) }
        #expect(fixture.grid.cursorRow == 0)
    }

    @Test("an arrow Quick View takes moves nothing, and nor does one with ⌘, ⌥ or ⌃")
    func arrowsThatDoNotMove() throws {
        let fixture = GridFixture(cursor: 20)
        fixture.recorder.takesQuickViewSteps = true
        fixture.grid.keyDown(with: try Self.key(125))
        #expect(fixture.recorder.calls == ["step 1"])
        #expect(fixture.grid.cursorRow == 20)
        fixture.recorder.takesQuickViewSteps = false
        for flags in [.command, .option, .control] as [NSEvent.ModifierFlags] {
            fixture.grid.keyDown(with: try Self.key(123, flags))
            #expect(fixture.grid.cursorRow == 20)
        }
    }

    @Test("an arrow in an empty grid does nothing, and from no cursor goes to the first tile")
    func arrowsWithNoCursor() throws {
        let empty = GridFixture(rows: 0)
        empty.grid.keyDown(with: try Self.key(125))
        #expect(empty.grid.cursorRow == -1)
        #expect(empty.grid.visibleRows.isEmpty)

        let fixture = GridFixture()
        fixture.grid.placeCursor(onRow: nil)
        fixture.grid.keyDown(with: try Self.key(125))
        #expect(fixture.grid.cursorRow == 0)
    }

    @Test("Esc cancels once, and Select All marks the pane and is live only over files")
    func actions() throws {
        let fixture = GridFixture()
        try #require(fixture.window.makeFirstResponder(fixture.grid))
        fixture.recorder.calls = []
        let escape = try PaneKeysTests.Press(
            name: "Esc", code: 53, characters: "\u{1B}", calls: []
        ).event
        KeyWindowStandIn.during(fixture.window) { fixture.grid.keyDown(with: escape) }
        #expect(fixture.recorder.calls == ["cancel"])

        let item = NSMenuItem(
            title: "",
            action: #selector(NSResponder.selectAll(_:)),
            keyEquivalent: ""
        )
        #expect(fixture.grid.validateUserInterfaceItem(item))
        #expect(!GridFixture(rows: 0).grid.validateUserInterfaceItem(item))
        fixture.grid.selectAll(nil)
        #expect(fixture.recorder.calls == ["cancel", "markAll"])
        #expect(fixture.grid.selectionIndexPaths.isEmpty)
    }

    // MARK: - Presses

    @Test("a plain click moves the cursor and scrolls nothing, and a second one opens on the way up")
    func clicks() throws {
        let fixture = GridFixture(focused: true)
        // The third line is cut off at the bottom.
        #expect(!fixture.grid.visibleRect.contains(fixture.grid.rect(ofRow: 7)))
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 7))
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 7))
        #expect(fixture.grid.cursorRow == 7)
        #expect(fixture.scrollView.contentView.bounds.minY == 0)
        #expect(fixture.recorder.calls == ["click 7"])

        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 7, clicks: 2))
        #expect(fixture.recorder.calls == ["click 7", "click 7"])
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 7, clicks: 2))
        #expect(fixture.recorder.calls == ["click 7", "click 7", "doubleClick 7"])
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 7, clicks: 2))
        #expect(fixture.recorder.calls.count == 3)
    }

    @Test("letting the second click go over another tile opens nothing")
    func clickLetGoElsewhere() throws {
        let fixture = GridFixture(focused: true)
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 1, clicks: 2))
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 2, clicks: 2))
        #expect(fixture.recorder.calls == ["click 1"])
    }

    @Test("a click with ⌘ or ⇧ is the pane's, and one between the tiles leaves the cursor")
    func otherClicks() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 2, .command))
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: nil))
        #expect(fixture.recorder.calls == ["click 2", "click -1"])
        #expect(fixture.grid.cursorRow == 4)
    }

    @Test(
        "a press reaches the grid wherever on a tile it lands, and a right click asks for its menu"
    )
    func pressesReachTheGrid() throws {
        let fixture = GridFixture()
        let tile = try #require(fixture.grid.tile(atRow: 1))
        for view in [tile, tile.pictureView, tile.nameLabel] as [NSView] {
            let middle = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
            #expect(fixture.scrollView.hitTest(fixture.scrollView.convert(middle, from: nil))
                === fixture.grid)
        }
        _ = fixture.grid.menu(for: try fixture.mouse(.rightMouseDown, onRow: 1))
        _ = fixture.grid.menu(for: try fixture.mouse(.rightMouseDown, onRow: nil))
        #expect(fixture.recorder.calls == ["menu 1", "menu -1"])
    }
}
