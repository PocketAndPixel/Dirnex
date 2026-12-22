import AppKit
import Testing

@testable import Dirnex

/// What a press means in a file pane before the view drawing it runs its own click
/// (`PaneSurface.takesPress`), on a view that is no table. `ForceClickRenameTests` and
/// `OpenInOtherPaneTests` drive the same presses through a real pane.
@MainActor
@Suite("Presses in a file pane")
struct PanePressTests {
    /// Press `row` and then press on hard, and answer whether the pane took the press from the view.
    private func press(
        _ row: Int, _ flags: NSEvent.ModifierFlags = [], clicks: Int = 1, on view: PlainSurface
    ) throws -> Bool {
        view.recorder.calls = []
        let event = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: .zero, modifierFlags: flags, timestamp: 0,
            windowNumber: 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1
        ))
        let taken = view.takesPress(event, onRow: row)
        for stage in [1, 2, 0] { view.forceClickStageChanged(to: stage) }
        return taken
    }

    @Test("a plain click on a row is the view's, and only a single one can become a Force Click")
    func plainPresses() throws {
        let view = PlainSurface()
        #expect(try !press(4, on: view))
        #expect(view.recorder.calls == ["click 4", "forceClick 4"])
        // The second click of a double-click has opened the row by the time its pressure arrives.
        #expect(try !press(4, clicks: 2, on: view))
        #expect(view.recorder.calls == ["click 4"])
    }

    @Test("a press with ⌘ or ⇧, and one on empty space, never reaches the view")
    func takenPresses() throws {
        let view = PlainSurface()
        #expect(try press(4, .command, on: view))
        #expect(view.recorder.calls == ["click 4"])
        #expect(try press(4, .shift, on: view))
        #expect(view.recorder.calls == ["click 4"])
        #expect(try press(-1, on: view))
        #expect(view.recorder.calls == ["click -1"])
    }

    @Test("the second click with ⌘ opens the row in the other pane, and a third does nothing")
    func commandDoubleClick() throws {
        let view = PlainSurface()
        #expect(try press(4, .command, clicks: 2, on: view))
        #expect(view.recorder.calls == ["commandDoubleClick 4"])
        #expect(try press(4, .command, clicks: 3, on: view))
        #expect(view.recorder.calls == [])
        #expect(try press(-1, .command, clicks: 2, on: view))
        #expect(view.recorder.calls == [])
    }
}
