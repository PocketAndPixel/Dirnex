import AppKit
import DirnexCore

/// The view that draws a file pane as a grid of tiles (PLAN.md §M47 Slice 4), or as Brief view's columns
/// of names (`GridPaneView+Brief`), over the same row numbers the list uses, `..` first. What a pane asks
/// of it is `PaneSurface` (`GridPaneView+Surface`), and the keys and presses it shares with the list are
/// `PaneSurface+Keys`. Its own are the arrows, which move by a tile and by a line (`PaneGeometry`).
///
/// **The cursor is this view's and not the collection view's selection.** The pane has one cursor and
/// any number of marks, neither of which is what `NSCollectionView` calls selected: a click there clears
/// the selection on empty space, and ⌘ and ⇧ extend it, while `reloadData` drops it. With selection off
/// nothing here has to undo that, and the marks stay where they are for the list, in `Panel`.
final class GridPaneView: NSCollectionView {
    weak var inputDelegate: PaneSurfaceInput?

    /// The press in progress, read for a Force Click.
    var forceClick = ForceClickRecognizer()

    /// The press in progress and what it may still become (`GridPaneView+Presses`).
    var press: GridPress?

    /// The rectangle being drawn over the tiles, if one is (`GridPaneView+Rectangle`).
    var rectangle: GridRectangle?

    /// The name open for typing, if one is (`GridPaneView+Rename`).
    var nameEditing: GridNameEditing?

    /// Where a drag over the pane would drop (`GridPaneView+Drop`).
    var dropTarget: GridDropTarget? {
        didSet { if dropTarget != oldValue { dropTargetChanged(from: oldValue) } }
    }

    /// The border around the pane while a drop would land in its folder.
    let dropBorder = GridOutlineView(.pane)

    /// When a drag last scrolled the grid.
    var lastDropScroll: TimeInterval = 0

    /// What AppKit asks about a drag that starts here.
    private lazy var dragSource = GridDragSource(grid: self)

    /// How a drag session starts. A test puts its own here, since AppKit's takes the real pointer.
    lazy var startDrag: ([NSDraggingItem], NSEvent) -> NSDraggingSession? = { [unowned self] in
        beginDraggingSession(with: $0, event: $1, source: dragSource)
    }

    /// How big the tiles are (`GridPaneView+TileSize`).
    var tileSize = GridTileSize.standard {
        didSet { if tileSize != oldValue { tileSizeChanged() } }
    }

    /// What Brief view's rows are measured by, or `nil` for a grid (`GridPaneView+Brief`).
    var brief: BriefMetrics? {
        didSet { if brief != oldValue { briefChanged(from: oldValue) } }
    }

    /// Whose a swipe over Brief view is (`GridPaneView+Brief`).
    var sidewaysScroll = SidewaysScroll()

    /// Tiles made while the pane was not being laid out (`GridPaneView+ScreenReader`).
    var itemsMadeToAnswer: [NSCollectionViewItem] = []
    private(set) var isLayingOut = false

    /// The tile drawn as the cursor, or `-1` for none.
    private(set) var cursorRow = -1

    /// Whether the pane has the keyboard, which is what gives the cursor its color. Kept rather than
    /// asked, because the window still names this view its first responder while it resigns.
    private var hasFocus = false

    init() {
        super.init(frame: .zero)
        collectionViewLayout = GridPaneLayout(scrolling: .vertical)
        register(FileTileItem.self, forItemWithIdentifier: FileTileItem.identifier)
        isSelectable = false
        focusRingType = .none
        backgroundColors = [.controlBackgroundColor]
        registerForDraggedTypes(PanelPasteboard.acceptedDragTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// The grid as it is now. Worked out on each asking and not read from the layout, which learns of a
    /// reload or a new width a pass later, when a key may already have asked.
    var geometry: any PaneGeometry {
        briefGeometry ?? GridGeometry(
            rowCount: rowCount, width: GridPaneLayout.viewport(for: self).width,
            tile: GridMetrics.tile(tileSize), spacing: GridMetrics.spacing
        )
    }

    // MARK: - The cursor

    /// Move the cursor and draw it, reporting the move.
    func setCursorRow(_ row: Int) {
        guard row != cursorRow else { return }
        let previous = cursorRow
        cursorRow = row
        drawCursor(onRow: previous)
        drawCursor(onRow: row)
        NSAccessibility.post(element: self, notification: .selectedChildrenChanged)
        inputDelegate?.paneSurfaceCursorDidMove(self)
    }

    /// Forget the cursor without a word, as a reload of the list does.
    func dropCursor() {
        cursorRow = -1
    }

    /// How the cursor looks on `row`'s tile: in the pane's color, in gray, or not there.
    func cursorLook(forRow row: Int) -> FileTileView.Cursor {
        guard row == cursorRow else { return .none }
        return hasFocus && window?.isKeyWindow == true ? .focused : .unfocused
    }

    private func drawCursor(onRow row: Int) {
        tile(atRow: row)?.cursor = cursorLook(forRow: row)
    }

    /// `row`'s tile, or `nil` for a row with no view, as one off screen has none.
    func tile(atRow row: Int) -> FileTileView? {
        guard row >= 0, row < rowCount else { return nil }
        return (item(at: IndexPath(item: row, section: 0)) as? FileTileItem)?.tile
    }

    // MARK: - Focus

    /// A collection view with selection off refuses the keyboard.
    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        let didBecome = super.becomeFirstResponder()
        if didBecome {
            hasFocus = true
            drawCursor(onRow: cursorRow)
            inputDelegate?.paneSurfaceDidBecomeFirstResponder(self)
        }
        return didBecome
    }

    override func resignFirstResponder() -> Bool {
        let didResign = super.resignFirstResponder()
        if didResign {
            hasFocus = false
            drawCursor(onRow: cursorRow)
        }
        return didResign
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Taken off screen by a command while the button is down: nobody will let go of it here.
        press = nil
        if window == nil { endRectangle(.ended) }
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            center.removeObserver(self, name: name, object: nil)
            guard let window else { continue }
            center.addObserver(
                self,
                selector: #selector(windowKeyDidChange),
                name: name,
                object: window
            )
        }
        // What a hover floating a long name listens for (`HoverExpansion`). The list asks for them too,
        // and is in no window while the grid is up.
        window?.acceptsMouseMovedEvents = true
    }

    @objc private func windowKeyDidChange() {
        drawCursor(onRow: cursorRow)
    }

    // MARK: - Actions

    /// Escape, which AppKit sends as this action (`FileTableView.cancelOperation`).
    /// A rectangle being drawn is given up first.
    override func cancelOperation(_ sender: Any?) {
        if rectangle != nil {
            endRectangle(.cancelled)
            return
        }
        inputDelegate?.paneSurfaceCancel(self)
    }

    /// ⌘A marks everything, and through the action rather than a key for the reason
    /// `FileTableView.selectAll` gives.
    override func selectAll(_ sender: Any?) {
        inputDelegate?.paneSurfaceMarkAll(self)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        inputDelegate?.paneSurface(self, menuForRow: row(at: event))
    }

    // MARK: - Keys

    override func keyDown(with event: NSEvent) {
        if takesKey(event) || takesArrow(event) { return }
        super.keyDown(with: event)
    }

    /// The arrows every pane leaves to the view: one tile along, or one line up or down. With ⇧ they do
    /// the same, as ⇧↑ and ⇧↓ do in the list. A chord is left alone.
    private func takesArrow(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        guard flags.isEmpty, let move = GridGeometry.Move(keyCode: event.keyCode) else { return false }
        if let target = geometry.row(move, from: cursorRow) { moveCursor(by: target - cursorRow) }
        return true
    }

    // MARK: - Under the pointer

    /// Every press in the grid is the grid's, except in a name open for typing. A tile has nothing to
    /// press of its own.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if let field = nameEditing?.field, hit.isDescendant(of: field) { return hit }
        return self
    }

    /// The row whose tile is under the pointer, or `-1` for the space between tiles.
    func row(at event: NSEvent) -> Int {
        geometry.row(at: convert(event.locationInWindow, from: nil)) ?? -1
    }

    /// The name on the tile at `point`, for a hover to float whole.
    func nameLabel(atWindowPoint point: NSPoint) -> NSTextField? {
        geometry.row(at: convert(point, from: nil)).flatMap { tile(atRow: $0)?.nameLabel }
    }

    // MARK: - Staying in place

    /// Where to be scrolled to once the tiles are laid out in their new places.
    private var originAfterLayout: NSPoint?

    /// Another number of columns or another size is about to move every tile: keep the cursor's line
    /// where it is on screen, or the first line there when the cursor is not on it
    /// (`PaneGeometry.origin`).
    ///
    /// With other rows as well, only for tiles of another size, which is Brief view getting a file with the
    /// longest name so far. Its rows are then a few off at most, and where they are is within a column.
    func tilesWillMove(from old: any PaneGeometry, to new: any PaneGeometry) {
        guard let clip = enclosingScrollView?.contentView,
              old.rowCount == new.rowCount || old.tile != new.tile else { return }
        // The pane has its new size already, and what counts is what it showed before: all of a line, or of
        // a column in Brief view.
        var shown = clip.bounds
        if brief == nil {
            shown.size.width = max(shown.width, old.contentSize.width)
        } else {
            shown.size.height = max(shown.height, old.contentSize.height)
        }
        let onScreen = old.rows(touching: shown)
        guard let anchor = onScreen.contains(cursorRow) ? cursorRow : onScreen.first,
              anchor < new.rowCount else { return }
        originAfterLayout = new.origin(keeping: anchor, from: old, in: clip.bounds)
    }

    /// The other shape begins at its first row. Once it is laid out, because AppKit scrolls to a place of
    /// its own when it is given another layout.
    func startFromTheFirstRow() {
        originAfterLayout = .zero
    }

    override func layout() {
        isLayingOut = true
        super.layout()
        isLayingOut = false
        takeDownTilesMadeToAnswer()
        placeNameField()
        guard let origin = originAfterLayout, let scrollView = enclosingScrollView else { return }
        originAfterLayout = nil
        scrollView.contentView.scroll(to: origin)
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }
}

// MARK: - Select All

extension GridPaneView: NSUserInterfaceValidations {
    /// Select All is live though nothing here can be selected, because it marks the pane.
    func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        item.action == #selector(selectAll(_:)) ? rowCount > 0 : true
    }
}

private extension GridGeometry.Move {
    init?(keyCode: UInt16) {
        switch keyCode {
        case 123: self = .left
        case 124: self = .right
        case 125: self = .down
        case 126: self = .up
        default: return nil
        }
    }
}
