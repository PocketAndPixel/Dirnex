import AppKit
import DirnexCore

/// `NSTableView` subclass that intercepts the file-manager key model before the
/// default table behavior. Arrow keys and mouse selection fall through to `super`,
/// which moves the cursor (the table's own selection); everything else — navigation,
/// marking, and type-to-filter — is routed to the controller via `PaneSurfaceInput`.
///
/// The list and the tree are drawn by it. What a pane asks of it is `PaneSurface`
/// (`FileTableView+Surface`), and the keys and clicks it shares with any other shape are
/// `PaneSurface+Keys`.
final class FileTableView: StripedTableView {
    weak var inputDelegate: PaneSurfaceInput?

    /// The row under the pointer, or `-1`. View-level state on purpose: it is *where the mouse is*,
    /// which no model here has an opinion about.
    private(set) var hoveredRow = -1

    /// The tree indent guide currently drawn as the active one, or `nil`. Derived by the controller
    /// (`updateTreeGuides`) and parked here because it is a fact about what is on screen — the
    /// render path reads it back per row, which is what keeps an O(rows) derivation from being paid
    /// once per row.
    var activeTreeGuide: TreeIndentGuide?

    /// Our own hover tracking area, held so `updateTrackingAreas` replaces exactly it. `NSTableView`
    /// installs tracking areas of its own and also owns them, so "remove every area owned by self"
    /// would take the table's with it.
    private var hoverTracking: NSTrackingArea?

    /// The press in progress, read for a Force Click (`FileTableView+ForceClick`). Armed by
    /// `takesPress` only for a plain single click on a row.
    var forceClick = ForceClickRecognizer()

    override var acceptsFirstResponder: Bool { true }

    // MARK: - Hover (the tree's active indent guide)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // A tracking area carrying `.mouseMoved` is **not** enough on its own — a window posts no
        // mouse-moved events at all until it is asked to (docs/NOTES.md ▸ AppKit). Without this the
        // pointer's row is only ever learned on entry, and the guide sticks on the first row hit.
        window?.acceptsMouseMovedEvents = true
        observeScrolling()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(
            // `.inVisibleRect` keeps it sized to whatever is scrolled into view, so a 100k-row table
            // needs no rect maintenance of its own.
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        updateHoveredRow(atWindowPoint: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHoveredRow(atWindowPoint: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredRow(-1)
    }

    /// The rows move under a stationary pointer when the list scrolls, and AppKit sends no
    /// mouse-moved event for that — so the hovered row has to be re-read from where the pointer
    /// still is. `NSClipView` posts this by default.
    private func observeScrolling() {
        NotificationCenter.default.removeObserver(
            self, name: NSView.boundsDidChangeNotification, object: nil
        )
        guard let clipView = enclosingScrollView?.contentView else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(contentViewDidScroll),
            name: NSView.boundsDidChangeNotification,
            object: clipView
        )
    }

    @objc private func contentViewDidScroll() {
        guard hoveredRow >= 0, let location = window?.mouseLocationOutsideOfEventStream else { return }
        updateHoveredRow(atWindowPoint: location)
    }

    private func updateHoveredRow(atWindowPoint windowPoint: NSPoint) {
        let point = convert(windowPoint, from: nil)
        setHoveredRow(visibleRect.contains(point) ? row(at: point) : -1)
    }

    private func setHoveredRow(_ row: Int) {
        guard row != hoveredRow else { return }
        hoveredRow = row
        inputDelegate?.paneSurface(self, didHoverRow: row)
    }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome {
            inputDelegate?.paneSurfaceDidBecomeFirstResponder(self)
        }
        return didBecome
    }

    /// The Escape key reaches AppKit as the `cancelOperation:` action rather than a
    /// plain `keyDown:` we can switch on, so we take it here — this clears the active
    /// type-to-filter (then the marks).
    override func cancelOperation(_ sender: Any?) {
        inputDelegate?.paneSurfaceCancel(self)
    }

    /// Cmd+A — mark every visible entry. Routed through the standard `selectAll:` action
    /// (bound to Cmd+A by the "Select All" menu item) rather than `keyDown:` so that, while
    /// an inline rename field is being edited, the *field editor* wins the shortcut and
    /// selects all of the name (extension included) instead of this marking the whole pane.
    override func selectAll(_ sender: Any?) {
        inputDelegate?.paneSurfaceMarkAll(self)
    }

    /// Keep the "Select All" menu item live even though the table is single-selection
    /// (`allowsMultipleSelection == false`), which would otherwise let `NSTableView` disable
    /// it — here `selectAll:` marks the whole pane rather than extending the row selection.
    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(selectAll(_:)) {
            return numberOfRows > 0
        }
        return super.validateUserInterfaceItem(item)
    }

    /// The triangle first, which only a tree in a table has; then what a press means in any file pane
    /// (`takesPress`), which is the controller's Finder-style selection. A plain click on a row is
    /// left to `super`, so the cursor moves and a drag-out can begin.
    override func mouseDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        // Before the triangle, whose press never gets as far as `takesPress`.
        forceClick.disarm()

        // A plain click on a folder's disclosure triangle toggles it here, at press time, and stops.
        // The triangle itself is transparent to the mouse (`DisclosureTriangleView.hitTest` → nil),
        // so the click lands on the table rather than on a button that would run its own tracking
        // loop — where a trackpad's small drift off the narrow glyph released outside it and the
        // toggle never fired. Deciding on mouse-down from the pointer's geometry removes tracking,
        // drift and the drag that `super.mouseDown` would otherwise start, and leaves the cursor put
        // (Finder's behavior — clicking a triangle never moves the selection).
        if flags.isEmpty, row >= 0,
           let cell = disclosureCell(atRow: row, windowPoint: event.locationInWindow) {
            cell.onDisclosureToggle?()
            return
        }

        if takesPress(event, onRow: row) { return }
        super.mouseDown(with: event)
    }

    /// The name cell on `row` whose disclosure triangle contains `windowPoint`, or `nil`. It reaches
    /// the cell through the row view's own subviews rather than `view(atColumn:row:)`, which was
    /// measured to return `nil` for a freshly clicked row. Only the name cell carries a triangle, so
    /// the other cells simply answer `false`.
    private func disclosureCell(atRow row: Int, windowPoint: NSPoint) -> FileCellView? {
        guard let rowView = rowView(atRow: row, makeIfNecessary: false) else { return nil }
        for case let cell as FileCellView in rowView.subviews
            where cell.isNameCell && cell.disclosureHitTarget(containsWindowPoint: windowPoint) {
            return cell
        }
        return nil
    }

    /// Right-click / Ctrl-click — hand the controller the row under the pointer and show what it
    /// builds. Overridden rather than setting a static `menu`, because the menu depends on *where*
    /// the click landed (a row, or the empty space below the list) and on what is marked, so it can
    /// only be assembled once the event is in hand.
    ///
    /// `NSTableView` does have `menu(for:)` on its own path, but its default also fiddles with the
    /// row selection to match the click; this pane has its own selection model (marks independent of
    /// the cursor), so the retargeting is the controller's to do.
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return inputDelegate?.paneSurface(self, menuForRow: row(at: point))
    }

    /// Every key a file pane gives a meaning is decoded in one place, whatever draws the rows
    /// (`PaneSurface+Keys`). What is left is the table's own: ↑ and ↓ move its selection.
    override func keyDown(with event: NSEvent) {
        if takesKey(event) { return }
        super.keyDown(with: event)
    }
}
