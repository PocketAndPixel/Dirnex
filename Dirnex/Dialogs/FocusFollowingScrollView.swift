import AppKit

/// A scroll view that keeps whatever holds keyboard focus inside it on screen.
///
/// AppKit does not do this for a key-view change. Measured live 2026-09-13 in Get Info ▸ Sharing:
/// Tab walked onto the "folders inherit" and "inherit only" checkboxes below the pane's fold and
/// left the pane where it was, so two presses landed on controls nobody could see — the order was
/// right and the focus was invisible. It only became reachable once Tab could reach checkboxes at
/// all (``KeyboardReachableControls``), which is why nothing had needed it before.
///
/// **It watches its window's first responder rather than being told**, so every way focus arrives —
/// Tab, Shift-Tab, a panel moving focus itself, a text field's field editor taking over — scrolls
/// the same way, with nothing for a caller to remember. A focus change outside this scroll view's
/// document leaves it alone. A field editor is traced back to the field it edits, since the editor
/// itself lives outside the document.
///
/// The focused control is revealed with ``focusMargin`` to spare, so the focus ring AppKit draws
/// outside a control's frame comes on screen with it.
@MainActor
final class FocusFollowingScrollView: NSScrollView {
    /// Room kept around a focused control when it is scrolled into sight.
    static let focusMargin: CGFloat = 8

    private var responderObservation: NSKeyValueObservation?

    private var underFloatingBar: [NSLayoutConstraint] = []
    private var besideBar: [NSLayoutConstraint] = []

    override var scrollerStyle: NSScroller.Style {
        didSet { followScrollerStyle() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        contentView = UprightClipView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        responderObservation = window?.observe(\.firstResponder) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.revealFocus() }
        }
    }

    /// Lays the document out by the first set while the scroll bar floats over it, and by the second beside
    /// one that takes room. The style can change with the pane on screen, when a mouse is plugged in or the
    /// setting is changed, and AppKit then sets ``scrollerStyle``.
    func constrain(underFloatingBar: [NSLayoutConstraint], besideBar: [NSLayoutConstraint]) {
        NSLayoutConstraint.deactivate(self.underFloatingBar + self.besideBar)
        self.underFloatingBar = underFloatingBar
        self.besideBar = besideBar
        followScrollerStyle()
    }

    private func followScrollerStyle() {
        let takesRoom = scrollerStyle == .legacy
        NSLayoutConstraint.deactivate(takesRoom ? underFloatingBar : besideBar)
        NSLayoutConstraint.activate(takesRoom ? besideBar : underFloatingBar)
    }

    /// Scroll the focused view into sight, if it lives in this scroll view's document.
    func revealFocus() {
        guard let document = documentView,
              let focused = focusedView,
              focused !== document,
              focused.isDescendant(of: document) else { return }
        let margin = Self.focusMargin
        let rect = focused.convert(focused.bounds, to: document).insetBy(dx: -margin, dy: -margin)
        document.scrollToVisible(rect)
    }

    /// The view holding focus, with a field editor traced back to the field it is editing.
    private var focusedView: NSView? {
        let responder = window?.firstResponder
        if let editor = responder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSView {
            return field
        }
        return responder as? NSView
    }
}

/// A clip view that moves up and down only.
///
/// Get Info's tabs lay their rows out 4 pt wider than the tab view leaves them, all of it margin, and a
/// pane that can move sideways by those 4 pt does: revealing a wide field with its margin, or a table
/// starting the edit of a cell (seen live on the other tags), slid every row to the left.
private final class UprightClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        rect.origin.x = 0
        return rect
    }
}
