import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// A drag over the grid (PLAN.md §M47 Slice 5): which tile it is on, what is lit, and the scrolling at the
/// edges. What a drop does is the pane's, and `DropReachTests`.
@MainActor
@Suite("Drops on the grid")
struct GridDropTests {
    private static func plan(highlighting row: Int?) -> PanelViewController.DropPlan {
        PanelViewController.DropPlan(
            kind: .copy, operation: .copy, destination: .local("/tmp/\(row ?? -1)"),
            sources: .fileURLs([]), highlightRow: row
        )
    }

    /// Row 4 is a folder, and row 5 a file, which drops into the pane's own folder.
    private func fixture() -> GridFixture {
        let fixture = GridFixture()
        fixture.plans = [
            4: Self.plan(highlighting: 4), 5: Self.plan(highlighting: nil),
            nil: Self.plan(highlighting: nil)
        ]
        return fixture
    }

    private func drag(over point: NSPoint, in fixture: GridFixture) -> StubDraggingInfo {
        let info = StubDraggingInfo(
            board: NSPasteboard(name: .init("app.dirnex.tests.grid")),
            mask: .copy
        )
        info.draggingLocation = fixture.grid.convert(point, to: nil)
        return info
    }

    private func drag(overRow row: Int, in fixture: GridFixture) -> StubDraggingInfo {
        let rect = fixture.grid.rect(ofRow: row)
        return drag(over: NSPoint(x: rect.midX, y: rect.midY), in: fixture)
    }

    /// The rows lit, and whether the whole pane is.
    private func lit(_ fixture: GridFixture) -> ([Int], Bool) {
        let rows = (0..<9).filter { fixture.grid.tile(atRow: $0)?.isDropTarget == true }
        return (rows, fixture.grid.dropBorder.superview === fixture.grid)
    }

    @Test("a folder's tile is lit, and over anything else the pane is")
    func highlights() {
        let fixture = fixture()
        #expect(fixture.grid.draggingEntered(drag(overRow: 4, in: fixture)) == .copy)
        #expect(lit(fixture) == ([4], false))
        // A tile filled in again under the drag stays lit.
        fixture.grid.reloadRow(4)
        #expect(lit(fixture) == ([4], false))
        #expect(fixture.grid.draggingUpdated(drag(overRow: 5, in: fixture)) == .copy)
        #expect(lit(fixture) == ([], true))
        #expect(fixture.grid.dropBorder.frame == fixture.grid.visibleRect)
        // Row 3 takes nothing.
        #expect(fixture.grid.draggingUpdated(drag(overRow: 3, in: fixture)) == [])
        #expect(lit(fixture) == ([], false))
        _ = fixture.grid.draggingUpdated(drag(over: NSPoint(x: 1, y: 100), in: fixture))
        #expect(lit(fixture) == ([], true))
        fixture.grid.draggingExited(nil)
        #expect(lit(fixture) == ([], false))
    }

    @Test("the border stays around the pane while the grid scrolls under the drag")
    func theBorderFollows() {
        let fixture = fixture()
        for _ in 0..<3 {
            let edge = NSPoint(x: 1, y: fixture.grid.visibleRect.maxY - 1)
            fixture.grid.lastDropScroll = 0
            _ = fixture.grid.draggingUpdated(drag(over: edge, in: fixture))
        }
        #expect(fixture.grid.visibleRect.minY > 0)
        #expect(fixture.grid.dropBorder.frame == fixture.grid.visibleRect)
    }

    @Test("letting go does what was shown, and puts the light out")
    func drops() {
        let fixture = fixture()
        let info = drag(overRow: 4, in: fixture)
        _ = fixture.grid.draggingEntered(info)
        #expect(fixture.grid.prepareForDragOperation(info))
        #expect(fixture.grid.performDragOperation(info))
        #expect(fixture.dropped.map(\.destination) == [.local("/tmp/4")])
        #expect(lit(fixture) == ([], false))
        #expect(!fixture.grid.performDragOperation(drag(overRow: 3, in: fixture)))
        #expect(fixture.dropped.count == 1)
    }

    @Test("the grid takes what the list takes")
    func types() {
        let types = Set(GridPaneView().registeredDraggedTypes)
        #expect(types.isSuperset(of: PanelPasteboard.acceptedDragTypes))
    }

    @Test("near an edge the grid scrolls, faster the nearer, and not past its ends")
    func scrolls() {
        let fixture = fixture()
        let clip = fixture.scrollView.contentView
        func scroll(at y: CGFloat) -> CGFloat {
            let before = clip.bounds.minY
            fixture.grid.scrollUnderDrag(at: NSPoint(x: 9, y: clip.bounds.minY + y), after: 0.05)
            return clip.bounds.minY - before
        }
        #expect(scroll(at: 5) == 0)
        #expect(scroll(at: 200) == 0)
        let slow = scroll(at: 380)
        let fast = scroll(at: 399)
        #expect(slow > 0)
        #expect(fast > slow)
        #expect(scroll(at: 1) < 0)
        // However long the pointer was away, one step is a step.
        let before = clip.bounds.minY
        fixture.grid.scrollUnderDrag(at: NSPoint(x: 9, y: before + 399), after: 60)
        #expect(clip.bounds.minY - before <= 120)
        let end = fixture.grid.bounds.height - clip.bounds.height
        clip.scroll(to: NSPoint(x: 0, y: end - 10))
        #expect(scroll(at: 399) == 10)
        #expect(scroll(at: 399) == 0)
    }
}
