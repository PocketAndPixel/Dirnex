import AppKit
import Testing

@testable import Dirnex

/// A window's opening size on a screen smaller than it. AppKit shrinks the window as it is shown and
/// still remembers the width that was asked for, which it gives back on the way out of full screen
/// (docs/NOTES.md ▸ Windows). So what has to fit is the size asked for, before the window is shown.
@MainActor
@Suite("A window opens no larger than its screen")
struct WindowFitsScreenTests {
    private func window(_ size: NSSize, resizable: Bool = true) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: resizable ? [.titled, .resizable] : [.titled],
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 180)
        return window
    }

    private func usable() throws -> NSRect {
        try #require(NSScreen.main).visibleFrame
    }

    @Test("a window larger than the screen asks for the whole usable area")
    func tooLarge() throws {
        let usable = try usable()
        let window = window(NSSize(width: usable.width + 276, height: usable.height + 70))
        window.centerOnScreen()
        #expect(window.frame == usable)
    }

    @Test("only the side that is too long is shortened")
    func tooWide() throws {
        let usable = try usable()
        let window = window(NSSize(width: usable.width + 276, height: 300))
        let height = window.frame.height
        window.centerOnScreen()
        #expect(window.frame.width == usable.width)
        #expect(window.frame.height == height)
    }

    @Test("a window that fits keeps its size")
    func fits() {
        let window = window(NSSize(width: 500, height: 300))
        let size = window.frame.size
        window.centerOnScreen()
        #expect(window.frame.size == size)
    }

    /// Its content has one size, and cutting it would hide the buttons at the foot.
    @Test("a window nobody can resize keeps its size")
    func fixedSize() throws {
        let window = try window(NSSize(width: usable().width + 276, height: 300), resizable: false)
        let size = window.frame.size
        window.centerOnScreen()
        #expect(window.frame.size == size)
    }

    @Test("a window is never made smaller than its least size")
    func leastSize() throws {
        let usable = try usable()
        let window = window(NSSize(width: usable.width + 276, height: 300))
        window.minSize.width = usable.width + 100
        window.centerOnScreen()
        #expect(window.frame.width == usable.width + 100)
    }

    /// The compare and merge windows, which open over the app's own.
    @Test("a window opened over another one fits the screen too")
    func overAnother() throws {
        let usable = try usable()
        let parent = window(NSSize(width: 500, height: 300))
        parent.centerOnScreen()
        let window = window(NSSize(width: usable.width + 276, height: usable.height + 70))
        DialogWindowPlacement.center(window, over: parent)
        #expect(window.frame.size == usable.size)
    }
}
