import AppKit

/// The scroll view of the Audio tab's tables of other tags, whose value column gives a scroll bar that
/// takes room the room it takes.
///
/// AppKit refits a table's last column when the visible part changes, but only for a table no wider than
/// that part. These two are a few points wider, so with scroll bars always shown the end of every value,
/// and the "…" of a long one, stood behind the bar.
final class TagTableScrollView: NSScrollView {
    private var barWidth: CGFloat = 0

    override func tile() {
        super.tile()
        let taken = scrollerStyle == .legacy ? verticalScroller?.frame.width ?? 0 : 0
        guard taken != barWidth,
              let column = (documentView as? NSTableView)?.tableColumns.last else { return }
        column.width += barWidth - taken
        barWidth = taken
    }
}
