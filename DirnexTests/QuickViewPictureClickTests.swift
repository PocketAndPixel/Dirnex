import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// A click on the picture in Quick View's player plays and pauses, in AVKit's half and in the core's
/// (asked 2026-12-13).
///
/// The clicks go through `NSWindow.sendEvent`, so the surface's hit test and AVKit's own click
/// recognizer are both in the way, as they are for a real one. That recognizer is why: calling the
/// click view's action would pass with the click never reaching it.
@Suite("Quick View ▸ a click on the picture plays and pauses")
@MainActor
struct QuickViewPictureClickTests {
    private static let budget = Duration.seconds(60)
    private static let middle = NSPoint(x: 400, y: 300)

    /// A surface in a window on screen, behind everything: off screen, a click view gets nothing.
    private func hosted(
        header: QuickViewPreviewView.Header = .pinned
    ) -> (view: QuickViewPreviewView, window: NSWindow) {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: header,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        let window = NSWindow(
            contentRect: view.frame,
            styleMask: [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        return (view, window)
    }

    /// Show `url` and answer the player once it is up, taking clicks in a window that is not key.
    private func show(_ url: URL, on view: QuickViewPreviewView) async throws -> QuickViewMediaView {
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
        let media = try #require(view.mediaView)
        media.pictureClickView.takesFirstMouse = true
        media.sampleBufferView.clickView.takesFirstMouse = true
        return media
    }

    private func send(
        _ type: NSEvent.EventType,
        at point: NSPoint,
        to window: NSWindow,
        clickCount: Int = 1,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        window.sendEvent(try #require(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: modifiers,
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: clickCount,
            pressure: type == .leftMouseUp ? 0 : 1
        )))
    }

    private func click(
        _ window: NSWindow,
        at point: NSPoint = middle,
        clickCount: Int = 1,
        modifiers: NSEvent.ModifierFlags = []
    ) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            try send(type, at: point, to: window, clickCount: clickCount, modifiers: modifiers)
        }
    }

    private enum Half: String, CaseIterable {
        case avKit, core
    }

    /// A minute-long film each half of the player opens.
    private func film(for half: Half, in tree: TempDirectory) async throws -> URL {
        switch half {
        case .avKit:
            let url = tree.root.appendingPathComponent("film.mp4")
            try await QuickViewMediaFixtures.writeMovie(to: url, seconds: 60)
            return url
        case .core:
            let url = tree.root.appendingPathComponent("film.mkv")
            try await MatroskaFixtures.writeMovie(to: url, seconds: 60, sound: false)
            return url
        }
    }

    @Test("a click plays, the next one pauses, and the header says so", arguments: Half.allCases)
    private func clickPlaysAndPauses(half: Half) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (view, window) = hosted()
        defer { window.orderOut(nil) }
        let media = try await show(try await film(for: half, in: tree), on: view)
        #expect((media.sampleBufferPlayer != nil) == (half == .core))
        #expect(!media.isPlaying)

        try click(window)
        #expect(media.isPlaying)
        #expect(view.headerView?.caption?.media?.isPlaying == true)
        try click(window)
        #expect(!media.isPlaying)
        #expect(view.headerView?.caption?.media?.isPlaying == false)
        media.stop()
    }

    @Test("a double-click is two clicks, and leaves the film as it was", arguments: Half.allCases)
    private func doubleClick(half: Half) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (view, window) = hosted()
        defer { window.orderOut(nil) }
        let media = try await show(try await film(for: half, in: tree), on: view)
        try click(window)
        #expect(media.isPlaying, "the first does not wait to see whether there is a second")
        try click(window, clickCount: 2)
        #expect(!media.isPlaying)
        media.stop()
    }

    /// Each followed by a plain click, which plays only if what came before it did nothing.
    @Test("a drag and a ⌃-click do nothing", arguments: Half.allCases)
    private func dragAndSecondaryClick(half: Half) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (view, window) = hosted()
        defer { window.orderOut(nil) }
        let media = try await show(try await film(for: half, in: tree), on: view)

        try send(.leftMouseDown, at: Self.middle, to: window)
        for step in 1...10 {
            let point = NSPoint(x: Self.middle.x + CGFloat(step * 8), y: Self.middle.y)
            try send(.leftMouseDragged, at: point, to: window)
        }
        try send(.leftMouseUp, at: NSPoint(x: Self.middle.x + 80, y: Self.middle.y), to: window)
        #expect(!media.isPlaying, "a drag")

        try click(window, modifiers: .control)
        #expect(!media.isPlaying, "a ⌃-click")

        try click(window)
        #expect(media.isPlaying, "the control")
        media.stop()
    }

    /// The core's timeline takes its own clicks, and a miss beside its slider must not play or pause.
    @Test("a click beside the timeline does nothing")
    func besideTheTimeline() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (view, window) = hosted()
        defer { window.orderOut(nil) }
        let media = try await show(try await film(for: .core, in: tree), on: view)
        let margin = NSPoint(x: 4, y: QuickViewSampleBufferView.timelineHeight / 2)
        try click(window, at: margin)
        #expect(!media.isPlaying)
        try click(window, at: NSPoint(x: 4, y: QuickViewSampleBufferView.timelineHeight + 4))
        #expect(media.isPlaying, "the control, on the black just above it")
        media.stop()
    }

    @Test("a sound plays and pauses the same way")
    func sound() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("tone.wav")
        try QuickViewMediaFixtures.writeSound(to: url, seconds: 60)
        let (view, window) = hosted()
        defer { window.orderOut(nil) }
        let media = try await show(url, on: view)
        try click(window)
        #expect(media.isPlaying)
        try click(window)
        #expect(!media.isPlaying)
        media.stop()
    }

    /// Full screen's header fades away, so a click there has to bring it back to show what it did.
    @Test("after a change of size the click works there, and brings a faded header back")
    func afterHandOff() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (pane, paneWindow) = hosted()
        let (full, fullWindow) = hosted(header: .floating)
        defer {
            paneWindow.orderOut(nil)
            fullWindow.orderOut(nil)
        }
        let url = try await film(for: .core, in: tree)
        let media = try await show(url, on: pane)
        pane.handOffMedia(to: full)
        #expect(try await show(url, on: full) === media)
        let reveals = full.headerFadeGeneration

        try click(fullWindow)
        #expect(media.isPlaying)
        #expect(full.headerFadeGeneration == reveals + 1)
        media.stop()
    }
}
