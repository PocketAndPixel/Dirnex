import Foundation

/// Where a pane's rows go when it is not a list: the grid's tiles (``GridGeometry``), which fill lines
/// across and scroll down, and Brief view's columns (``BriefGeometry``), which fill downwards and scroll
/// sideways (PLAN.md §M47).
///
/// The view that draws either asks only this, so its keys, its mouse and its scrolling have no second
/// copy for the second shape. A row is a position in what the pane displays, and coordinates are flipped.
public protocol PaneGeometry: Sendable {
    var rowCount: Int { get }

    /// The size of one row's rectangle.
    var tile: CGSize { get }

    /// How many rows fill one line before the next begins: a line across in the grid, a column in Brief
    /// view.
    var rowsPerLine: Int { get }

    /// The size of everything, which is what the scroll view scrolls.
    var contentSize: CGSize { get }

    /// Where `row` is drawn, or an empty rectangle for a row that is not there.
    func frame(ofRow row: Int) -> CGRect

    /// The row drawn at `point`, or `nil` for the space between rows and past the last one.
    func row(at point: CGPoint) -> Int?

    /// The rows `rect` reaches into.
    func rows(touching rect: CGRect) -> IndexSet

    /// The row an arrow takes the cursor to from `row`, or `nil` when there are none.
    func row(_ move: GridGeometry.Move, from row: Int) -> Int?

    /// How many rows Page Up and Page Down move with `size` on screen, at least one line's.
    func pageStep(in size: CGSize) -> Int

    /// What has to be on screen for `row` to be, when `visible` is now.
    func area(showing row: Int, from visible: CGRect) -> CGRect

    /// Where to be scrolled to for `row` to stay where it was on screen, when this replaces `old` and
    /// `visible` was on screen.
    func origin(keeping row: Int, from old: any PaneGeometry, in visible: CGRect) -> CGPoint
}
