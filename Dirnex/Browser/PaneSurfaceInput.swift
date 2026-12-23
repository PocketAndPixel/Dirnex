import AppKit
import DirnexCore

/// What the view drawing a file pane's rows (`PaneSurface`) forwards to its controller: the keys,
/// the clicks and the drags. Kept as an explicit protocol (rather than target/action) so the Total
/// Commander key model — where Space marks and the cursor is separate from selection — stays
/// readable and testable, and so it can be regenerated from the action registry in M3.
@MainActor
protocol PaneSurfaceInput: AnyObject {
    /// Return / Enter / Cmd+Down — open the directory under the cursor or launch the file.
    func paneSurfaceOpenSelection(_ surface: any PaneSurface)
    /// Cmd+Return / Cmd+Enter — open the folder or archive under the cursor in a new tab of the
    /// other pane.
    func paneSurfaceOpenSelectionInOtherPane(_ surface: any PaneSurface)
    /// The second click of a Cmd-double-click on `row` — what Cmd+Return does, for the row clicked.
    /// The first click has already toggled that row's mark as any Cmd-click does.
    func paneSurface(_ surface: any PaneSurface, didCommandDoubleClickRow row: Int)
    /// Cmd+Up — navigate to the parent directory (unconditional, ignores any filter).
    func paneSurfaceGoToParent(_ surface: any PaneSurface)
    /// Backspace — trim the active type-to-filter, or go to the parent when it is empty.
    func paneSurfaceBackspace(_ surface: any PaneSurface)
    /// Esc — clear the filter, then (if none) clear the marks.
    func paneSurfaceCancel(_ surface: any PaneSurface)
    /// A printable character was typed — append it to the type-to-filter.
    func paneSurface(_ surface: any PaneSurface, didType text: String)
    /// Space / Insert — toggle the cursor row's mark and advance (TC's mark-a-run gesture).
    func paneSurfaceToggleMarkAndAdvance(_ surface: any PaneSurface)
    /// Tab — hand keyboard focus to the other pane.
    func paneSurfaceSwitchPanel(_ surface: any PaneSurface)
    /// Cmd+A — mark every visible entry.
    func paneSurfaceMarkAll(_ surface: any PaneSurface)
    /// `*` — invert the mark set.
    func paneSurfaceInvertMarks(_ surface: any PaneSurface)
    /// Keypad `+` — add entries matching a wildcard to the marks (TC's "select group").
    func paneSurfaceSelectByPattern(_ surface: any PaneSurface)
    /// Keypad `-` — remove entries matching a wildcard from the marks (TC's "unselect group").
    func paneSurfaceDeselectByPattern(_ surface: any PaneSurface)
    /// Cmd+Y — toggle the Quick Look preview panel.
    func paneSurfaceToggleQuickLook(_ surface: any PaneSurface)
    /// An arrow key — step the cursor one file while a full-size Quick View covers the list
    /// (PLAN.md §M11). Returns `true` when the arrows belong to Quick View, whether or not the
    /// cursor could move: at the ends of the list they stop rather than falling through to the
    /// surface, and they never reach `..`.
    func paneSurface(_ surface: any PaneSurface, stepQuickViewCursorBy delta: Int) -> Bool
    /// ⇧ with an arrow, Page Up/Down or Home/End — scroll the Quick View preview on screen, at any of
    /// its three sizes. Returns `true` when a preview is up, whether or not it could scroll, so the key
    /// never also moves the cursor; `false` with none, and the key does what it always did.
    func paneSurface(_ surface: any PaneSurface, scrollQuickView move: QuickViewScroll) -> Bool

    /// → in tree mode (PLAN.md §M15 Slice 4) — expand the closed folder under the cursor, or step
    /// into an open one. Returns `false` in list mode, so the arrow falls through to the surface
    /// unchanged there.
    func paneSurfaceExpandOrStepIn(_ surface: any PaneSurface) -> Bool
    /// ← in tree mode — collapse the open folder under the cursor, or step out to its parent's row.
    /// Returns `false` in list mode.
    func paneSurfaceCollapseOrStepOut(_ surface: any PaneSurface) -> Bool

    /// The lowest row the cursor may land on. `..` is off limits while a full-size Quick View
    /// covers the list — it is not a file to preview, so Home and Page Up stop at the first real
    /// row instead of parking on it and showing an empty surface.
    func paneSurfaceMinimumCursorRow(_ surface: any PaneSurface) -> Int
    /// A bare function key (F1–F12) reached the surface unclaimed by a menu key-equivalent — the
    /// function bar dispatches its slot's command, if any. Returns `true` when a slot handled it.
    func paneSurface(_ surface: any PaneSurface, functionKey number: Int) -> Bool
    /// Cmd+L — edit the location as text in the path bar.
    func paneSurfaceEditPath(_ surface: any PaneSurface)
    /// Cmd+Shift+N (also File ▸ New Folder / F7) — create a folder here.
    func paneSurfaceNewFolder(_ surface: any PaneSurface)
    /// Cmd+Delete (also File ▸ Move to Trash / F8) — move the selection to the Trash.
    func paneSurfaceDeleteToTrash(_ surface: any PaneSurface)
    /// Cmd+Shift+Delete (also Delete Immediately / Shift+F8) — delete permanently.
    func paneSurfaceDeletePermanently(_ surface: any PaneSurface)
    /// The cursor is drawn on another row, whether the user moved it or the pane placed it
    /// (`PaneSurface.placeCursor(onRow:)`), which the pane tells apart itself.
    func paneSurfaceCursorDidMove(_ surface: any PaneSurface)
    /// A plain double-click on `row` — open it, or go up on `..`.
    func paneSurface(_ surface: any PaneSurface, didDoubleClickRow row: Int)
    /// The surface became first responder — its pane should become the active one.
    func paneSurfaceDidBecomeFirstResponder(_ surface: any PaneSurface)
    /// A right-click (or Ctrl-click) landed on `row`, or `-1` in the empty space below the rows —
    /// the pane's context menu for it.
    func paneSurface(_ surface: any PaneSurface, menuForRow row: Int) -> NSMenu?
    /// A mouse button went down on `row` (or `-1` in empty space) with `modifiers`
    /// held — the Finder-style click selection (plain / Cmd-toggle / Shift-range).
    /// Returns `true` when the controller consumed it as a modifier selection and the
    /// surface should skip its own click handling (no cursor move, no drag); `false` for a
    /// plain click, which the surface still runs for cursor movement and drag-out.
    func paneSurface(
        _ surface: any PaneSurface,
        didClickRow row: Int,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool
    /// A plain click on `row` was pressed on into a Force Click, the deeper second click of a Force
    /// Touch trackpad. It arrives once the button is up, after the click has put the cursor on `row`.
    func paneSurface(_ surface: any PaneSurface, didForceClickRow row: Int)
    /// The pointer moved onto `row`, or `-1` when it left the pane's rows. Only the tree's active
    /// indent guide reads it today; the cursor and the marks are deliberately untouched by hovering.
    func paneSurface(_ surface: any PaneSurface, didHoverRow row: Int)
    /// A drag is starting on `row`: the writers it carries in place of that row's own, or `nil` to
    /// drag the row alone. Asked before the drag session exists (`FileTableView+Drag`).
    func paneSurface(
        _ surface: any PaneSurface,
        dragWritersFromRow row: Int
    ) -> [any NSPasteboardWriting]?
    /// A drag session started on `row`.
    func paneSurface(
        _ surface: any PaneSurface,
        didBegin session: NSDraggingSession,
        fromRow row: Int
    )
    /// The pointer moved during a drag this surface started.
    func paneSurfaceDraggingSessionMoved(_ surface: any PaneSurface)
    /// A drag this surface started is over, and `operation` is what the drop came to.
    func paneSurface(_ surface: any PaneSurface, didEndDragWith operation: NSDragOperation)
    /// A drag that began in the space between the rows is drawing a rectangle, which marks what it
    /// covers. Only a view with such space between its rows has one: the list has none.
    func paneSurface(_ surface: any PaneSurface, marking rectangle: MarkingRectangle)
}

/// What a rectangle drawn over a pane's rows has come to. The pane hears `began` once, `covers`
/// whenever other rows are under it, and one of the last two at the end.
enum MarkingRectangle: Equatable {
    /// With ⌘ held it flips the marks of what it covers, and without adds to them.
    case began(flipping: Bool)
    /// The rows under it now, all of them.
    case covers(IndexSet)
    /// Let go of: the marks stay.
    case ended
    /// Given up with Escape: the marks go back to what they were.
    case cancelled
}
