import AppKit

extension NSWindow {
    /// Positions the window at the true center of its screen's usable area — the `visibleFrame`,
    /// which excludes the menu bar and the Dock.
    ///
    /// AppKit's own `center()` biases the window *above* the vertical midpoint by design, and it
    /// must be called once the window already has its final size. This helper puts the window
    /// dead-center instead, and is used for the app's default first-run placement and for the
    /// Settings window so both open centered by default.
    func centerOnScreen() {
        guard let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        shrink(toFit: visible)
        setFrameOrigin(NSPoint(
            x: visible.midX - frame.width / 2,
            y: visible.midY - frame.height / 2
        ))
    }

    /// Make a window about to open no larger than `visible`, a screen's usable area.
    ///
    /// AppKit shrinks a window too large for its screen by itself as it is shown, but remembers the
    /// width that was asked for and gives it back on the way out of full screen: on a 1024 pt screen a
    /// 1300 pt window came back 1300 wide, its right edge out of reach (probed 2026-12-23). A window
    /// nobody can resize keeps its size, since its content has no other.
    func shrink(toFit visible: NSRect) {
        guard styleMask.contains(.resizable) else { return }
        let fitting = NSSize(
            width: max(min(frame.width, visible.width), minSize.width),
            height: max(min(frame.height, visible.height), minSize.height)
        )
        guard fitting != frame.size else { return }
        setFrame(NSRect(origin: frame.origin, size: fitting), display: false)
    }
}
