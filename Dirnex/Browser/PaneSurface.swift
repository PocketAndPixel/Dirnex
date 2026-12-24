import AppKit

/// What a file pane asks of the view that draws its rows (PLAN.md §M47 Slice 1).
///
/// `FileTableView` is the first to answer it. A pane that talked to the table directly could never be
/// drawn any other way without a second copy of its keys, its cursor and its refreshes, which is why
/// M15 cut the thumbnail grid (HISTORY.md §M15). So the pane speaks through this, and only the files
/// that are about the table itself name `tableView` (columns, headers, row height, the tree's guides):
/// `PaneSurfaceRuleTests` holds the list of them.
///
/// **A row is a position in what the pane displays, whatever shape it is drawn in.** Row 0 is `..`
/// where there is one, and the rest are `Panel.displayedEntries` in order (`entryIndex(forRow:)`,
/// `row(forEntryIndex:)`). Nothing here says that rows run down the pane one under another: a grid
/// puts several on a line, and Brief view fills downwards and scrolls sideways.
///
/// Constrained to `NSView`, so a surface is what menus pop up in, sheets of tags anchor to and the
/// window makes first responder.
@MainActor
protocol PaneSurface: NSView {
    /// Who hears the keys and the clicks. `weak` in the view that stores it.
    var inputDelegate: (any PaneSurfaceInput)? { get set }

    /// The press in progress, read for a Force Click. ``takesPress(_:onRow:)`` arms it.
    var forceClick: ForceClickRecognizer { get set }

    // MARK: The cursor

    /// How many rows there are, `..` included.
    var rowCount: Int { get }

    /// The row drawn as the cursor, or `-1` for none. This is where the user is *now*, which can be
    /// ahead of `Panel.cursor` for a run-loop turn (`reconcileCursorFromTable`).
    var cursorRow: Int { get }

    /// Draw the cursor on `row`, or nowhere for `nil`, without scrolling.
    ///
    /// The surface reports the move through ``PaneSurfaceInput/paneSurfaceCursorDidMove(_:)`` exactly
    /// as it reports one the user made, and the pane ignores the report while it is the one placing
    /// the cursor (`isSyncingSelection`). `NSTableView` posts for both on its own. A view that posts
    /// only for the user's own moves has to make the call here.
    func placeCursor(onRow row: Int?)

    /// Bring `row` on screen, moving as little as that takes.
    func scrollRowToVisible(_ row: Int)

    /// How many rows Page Up and Page Down move, at least 1: what is on screen, less enough to keep
    /// the place.
    var pageStep: Int { get }

    // MARK: Drawing

    /// Ask for every row again. The cursor may not be drawn afterwards, so every caller places it
    /// again (`reloadEverything`, `renderRefresh`, `redrawAfterSelectionChange`).
    func reloadRows()

    /// Ask for one row again, leaving the rest and the cursor alone. Nothing happens for a row that
    /// is not there.
    func reloadRow(_ row: Int)

    /// The rows at least partly on screen.
    var visibleRows: Range<Int> { get }

    /// Where `row` is drawn, in the surface's own flipped coordinates, or an empty rectangle for a row
    /// that is not there.
    func rect(ofRow row: Int) -> NSRect

    /// Where Quick Look's panel grows out of for `row` and shrinks back into: the row itself, unless the
    /// view draws a picture of the file big enough to be what it grows from.
    func previewFrame(ofRow row: Int) -> NSRect

    /// The side of the square a row's icon or picture is drawn in, in points.
    var iconSize: CGFloat { get }

    /// The view showing `row`'s icon, or `nil` for a row with no view, as one off screen has none.
    func iconView(atRow row: Int) -> NSImageView?

    /// The field showing `row`'s name, which inline rename makes editable. `nil` for a row with no
    /// view, unless `makeIfNecessary` has it built.
    func nameField(atRow row: Int, makeIfNecessary: Bool) -> NSTextField?
}

extension PaneSurface {
    func previewFrame(ofRow row: Int) -> NSRect { rect(ofRow: row) }
}
