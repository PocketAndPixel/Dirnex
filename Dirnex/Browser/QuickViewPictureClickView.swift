import AppKit

/// Takes a click on the picture in Quick View's player, which plays and pauses as ⌘P does. Clear, and
/// laid over the picture in both of the player's halves: in AVKit's `contentOverlayView`, which lies
/// under its controls, and over the picture above the core's timeline. So a click on a control never
/// gets here.
///
/// **A click recognizer, not `mouseDown`.** AVKit keeps a click recognizer of its own on the view
/// around this one, and on macOS 27.2 the press it claims never arrives as a `mouseDown`: an override
/// here heard drags and no click at all. On 26.6 it heard both (probed 2026-12-13). A recognizer here
/// hears every click on either, and leaves a drag alone.
///
/// Every click counts, so a double-click ends where it began. A click that only brings the window
/// forward does nothing else, as everywhere a view does not ask for it.
@MainActor
final class QuickViewPictureClickView: NSView, NSGestureRecognizerDelegate {
    var onClick: (() -> Void)?
    /// Whether a click in a window that is not key counts. Set by the tests alone: their host is never
    /// the active app, and AppKit keeps such a press for bringing the window forward.
    var takesFirstMouse = false

    init() {
        super.init(frame: .zero)
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:)))
        click.delegate = self
        addGestureRecognizer(click)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { takesFirstMouse }

    /// A ⌃-click is a secondary click, which asks for a menu.
    func gestureRecognizer(
        _ gestureRecognizer: NSGestureRecognizer,
        shouldAttemptToRecognizeWith event: NSEvent
    ) -> Bool {
        !event.modifierFlags.contains(.control)
    }

    @objc private func clicked(_ sender: NSClickGestureRecognizer) {
        onClick?()
    }
}
