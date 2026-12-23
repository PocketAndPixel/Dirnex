import AppKit
import Testing

@testable import Dirnex

/// A drag that starts in the grid (PLAN.md §M47 Slice 5): of a tile, or between the tiles, where it draws
/// a rectangle. A real drag session takes the real pointer, so the grid hands the items to the fixture.
@MainActor
@Suite("Drags that start in the grid")
struct GridDragTests {
    private func moved(_ event: NSEvent, by delta: CGFloat, in fixture: GridFixture) throws -> NSEvent {
        let point = fixture.grid.convert(event.locationInWindow, from: nil)
        return try fixture.mouse(.leftMouseDragged, at: NSPoint(x: point.x + delta, y: point.y))
    }

    // MARK: - A tile

    @Test("a tile is dragged once the pointer has gone far enough, and once only")
    func dragsATile() throws {
        let fixture = GridFixture(focused: true)
        let press = try fixture.mouse(.leftMouseDown, onRow: 4)
        fixture.grid.mouseDown(with: press)
        fixture.grid.mouseDragged(with: try moved(press, by: 3, in: fixture))
        #expect(fixture.drags.isEmpty)
        fixture.grid.mouseDragged(with: try moved(press, by: 5, in: fixture))
        fixture.grid.mouseDragged(with: try moved(press, by: 9, in: fixture))
        let items = try #require(fixture.drags.first)
        #expect(fixture.drags.count == 1)
        #expect(items.count == 1)
        #expect((items[0].item as? NSPasteboardItem)?.string(forType: .string) == "name 4")
        #expect(items[0].draggingFrame == fixture.grid.rect(ofRow: 4))
        #expect(items[0].imageComponents?.first?.contents is NSImage)
        // The press put the cursor there, as a click does.
        #expect(fixture.grid.cursorRow == 4)
        #expect(fixture.recorder.rectangles.isEmpty)
    }

    @Test("a tile among the marked ones drags them all, under one picture")
    func dragsTheMarkedSet() throws {
        let fixture = GridFixture(focused: true)
        fixture.recorder.markedWriters = [NSPasteboardItem(), NSPasteboardItem(), NSPasteboardItem()]
        let press = try fixture.mouse(.leftMouseDown, onRow: 4)
        fixture.grid.mouseDown(with: press)
        fixture.grid.mouseDragged(with: try moved(press, by: 5, in: fixture))
        let items = try #require(fixture.drags.first)
        #expect(items.map { ($0.imageComponents ?? []).count } == [1, 0, 0])
    }

    @Test("`..` is not dragged, and nor is a tile pressed with ⌘")
    func notDragged() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        for (row, flags) in [(0, []), (4, .command)] as [(Int, NSEvent.ModifierFlags)] {
            let press = try fixture.mouse(.leftMouseDown, onRow: row, flags)
            fixture.grid.mouseDown(with: press)
            fixture.grid.mouseDragged(with: try moved(press, by: 9, in: fixture))
            fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: row, flags))
        }
        #expect(fixture.drags.isEmpty)
        #expect(fixture.recorder.rectangles.isEmpty)
    }

    @Test("a second click that turns into a drag opens nothing, and pressing hard renames nothing")
    func aDragIsNoClick() throws {
        // Hard before the drag, and hard only during it.
        for before in [[1, 2], [1]] {
            let fixture = GridFixture(focused: true)
            let press = try fixture.mouse(.leftMouseDown, onRow: 4)
            fixture.grid.mouseDown(with: press)
            for stage in before { fixture.grid.pressureReached(stage: stage) }
            fixture.grid.mouseDragged(with: try moved(press, by: 5, in: fixture))
            for stage in [1, 2, 0] { fixture.grid.pressureReached(stage: stage) }
            fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 4))
            #expect(fixture.recorder.calls == ["click 4"])
        }

        let fixture = GridFixture(focused: true)
        let second = try fixture.mouse(.leftMouseDown, onRow: 4, clicks: 2)
        fixture.grid.mouseDown(with: second)
        fixture.grid.mouseDragged(with: try moved(second, by: 5, in: fixture))
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 4, clicks: 2))
        #expect(fixture.recorder.calls == ["click 4"])
        #expect(fixture.drags.count == 1)
    }

    @Test("what a drag offers other apps and Dirnex, and what the pane hears of it")
    func theSource() {
        let fixture = GridFixture()
        let source = GridDragSource(grid: fixture.grid)
        let session = NSDraggingSession()
        #expect(
            source.draggingSession(session, sourceOperationMaskFor: .outsideApplication) == .copy
        )
        #expect(source.draggingSession(session, sourceOperationMaskFor: .withinApplication)
            == [.copy, .move])
        source.draggingSession(session, movedTo: .zero)
        source.draggingSession(session, endedAt: .zero, operation: .copy)
        #expect(fixture.recorder.calls == ["dragMoved", "dragEnded 1"])
    }

    @Test("the picture carried has no cursor's fill in it, and the tile keeps its own")
    func thePicture() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let tile = try #require(fixture.grid.tile(atRow: 4))
        #expect(tile.cursor == .focused)
        let picture = tile.dragPicture()
        #expect(tile.cursor == .focused)
        #expect(picture.frame == tile.bounds)
        let image = try #require(picture.contents as? NSImage)
        let bitmap = try #require(image.representations.first as? NSBitmapImageRep)
        // Between the picture and the edge there is nothing but the fill.
        #expect(bitmap.colorAt(x: 6, y: bitmap.pixelsHigh / 2)?.alphaComponent == 0)
    }

    // MARK: - Force Click

    /// The grid hears of the pressure while the button is down, and the list once it is up.
    @Test("a Force Click is answered when the button comes up")
    func forceClick() throws {
        let fixture = GridFixture(focused: true)
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 4))
        for stage in [1, 2, 2, 1, 0] { fixture.grid.pressureReached(stage: stage) }
        #expect(fixture.recorder.calls == ["click 4"])
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 4))
        #expect(fixture.recorder.calls == ["click 4", "forceClick 4"])
    }

    @Test("pressure that arrives after the button is up counts too, and an ordinary press does not")
    func lateForceClick() throws {
        let fixture = GridFixture(focused: true)
        for stages in [[1, 0], [1, 2, 0]] {
            fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 4))
            fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 4))
            fixture.recorder.calls = []
            for stage in stages { fixture.grid.pressureReached(stage: stage) }
            #expect(fixture.recorder.calls == (stages.contains(2) ? ["forceClick 4"] : []))
        }
    }

    // MARK: - A rectangle

    /// From the space at the left of the first line to the middle of `row`.
    private func rectangle(
        to row: Int, _ flags: NSEvent.ModifierFlags = [], in fixture: GridFixture
    ) throws {
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: nil, flags))
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, onRow: row, flags))
    }

    private var outlines: (GridFixture) -> [GridOutlineView] {
        { $0.grid.subviews.compactMap { $0 as? GridOutlineView } }
    }

    @Test("a drag between the tiles covers what it reaches, and lets go of it again")
    func drawsARectangle() throws {
        let fixture = GridFixture(cursor: 8, focused: true)
        try rectangle(to: 4, in: fixture)
        #expect(outlines(fixture).count == 1)
        #expect(outlines(fixture).first?.frame.maxX == fixture.grid.rect(ofRow: 4).midX)
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, onRow: 1))
        // Within the same tiles nothing new is said.
        let inside = NSPoint(x: fixture.grid.rect(ofRow: 1).midX + 9, y: 40)
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: inside))
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 1))
        #expect(fixture.recorder.rectangles == [
            .began(flipping: false), .covers([0, 1, 3, 4]), .covers([0, 1]), .ended
        ])
        #expect(outlines(fixture).isEmpty)
        #expect(fixture.grid.cursorRow == 8)
        #expect(fixture.recorder.calls == ["click -1"])
        #expect(fixture.drags.isEmpty)
    }

    @Test("⌘ flips, and gives the pane the keyboard too")
    func flips() throws {
        let fixture = GridFixture()
        try rectangle(to: 0, .command, in: fixture)
        #expect(fixture.recorder.rectangles.first == .began(flipping: true))
        #expect(fixture.window.firstResponder === fixture.grid)
    }

    @Test("a click between the tiles draws none, and Escape gives one up")
    func noRectangle() throws {
        let fixture = GridFixture(focused: true)
        let press = try fixture.mouse(.leftMouseDown, onRow: nil)
        fixture.grid.mouseDown(with: press)
        fixture.grid.mouseDragged(with: try moved(press, by: 2, in: fixture))
        fixture.grid.mouseUp(with: press)
        #expect(fixture.recorder.rectangles.isEmpty)

        try rectangle(to: 4, in: fixture)
        fixture.recorder.calls = []
        fixture.grid.cancelOperation(nil)
        #expect(fixture.recorder.rectangles.last == .cancelled)
        #expect(outlines(fixture).isEmpty)
        // Escape was the rectangle's, and what is left of the drag is nobody's.
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, onRow: 7))
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 7))
        #expect(fixture.recorder.calls.isEmpty)
        #expect(fixture.recorder.rectangles.last == .cancelled)
    }

    @Test("taken off screen with the button down, the grid keeps what was covered and lets go")
    func leavesTheWindow() throws {
        let fixture = GridFixture(focused: true)
        try rectangle(to: 4, in: fixture)
        fixture.scrollView.documentView = NSView()
        #expect(fixture.recorder.rectangles.last == .ended)
        #expect(fixture.grid.rectangle == nil)
    }

    @Test("a pointer held still below the pane goes on scrolling, and the rectangle with it")
    func scrolls() throws {
        let fixture = GridFixture(focused: true)
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: nil))
        let below = NSPoint(
            x: fixture.grid.rect(ofRow: 1).midX,
            y: fixture.grid.visibleRect.maxY + 40
        )
        fixture.grid.mouseDragged(with: try fixture.mouse(.leftMouseDragged, at: below))
        let first = fixture.scrollView.contentView.bounds.minY
        #expect(first > 0)
        for _ in 0..<10 { fixture.grid.scrollRectangle() }
        #expect(fixture.scrollView.contentView.bounds.minY > first)
        guard case let .covers(rows) = fixture.recorder.rectangles.last else {
            Issue.record("no rows covered")
            return
        }
        #expect(rows.contains(0))
        #expect((rows.max() ?? 0) > 9)
        // Back inside, held still, it stays where it is.
        fixture.grid.mouseDragged(with: try fixture.mouse(
            .leftMouseDragged, at: NSPoint(x: 200, y: fixture.grid.visibleRect.midY)
        ))
        let settled = fixture.scrollView.contentView.bounds.minY
        fixture.grid.scrollRectangle()
        #expect(fixture.scrollView.contentView.bounds.minY == settled)
        fixture.grid.mouseUp(with: try fixture.mouse(.leftMouseUp, onRow: 0))
        #expect(fixture.grid.rectangle == nil)
    }
}
