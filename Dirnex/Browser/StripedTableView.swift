import AppKit

/// A table whose rows are ``RoundedRowView``s wherever its delegate makes none of its own.
class RoundedTableView: NSTableView {
    override func makeView(
        withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?
    ) -> NSView? {
        super.makeView(withIdentifier: identifier, owner: owner)
            ?? RoundedRowView.template(for: identifier)
    }
}

/// A table with alternating rows, on the rows and in the space under them. Every striped table in the app is
/// one of these, or a ``StripedOutlineView``, and none sets `usesAlternatingRowBackgroundColors`, which
/// would draw AppKit's square stripes as well (``RowStripes``).
class StripedTableView: RoundedTableView {
    private let stripes = RowStripesView()

    override func layout() {
        super.layout()
        stripes.follow(self)
    }

    /// Rows put in or taken out move the ones below them, and AppKit does that without a layout.
    override func didAdd(_ rowView: NSTableRowView, forRow row: Int) {
        super.didAdd(rowView, forRow: row)
        needsLayout = true
    }

    override func didRemove(_ rowView: NSTableRowView, forRow row: Int) {
        super.didRemove(rowView, forRow: row)
        needsLayout = true
    }
}

/// ``StripedTableView`` for an outline, which is a table underneath.
class StripedOutlineView: NSOutlineView {
    private let stripes = RowStripesView()

    override func makeView(
        withIdentifier identifier: NSUserInterfaceItemIdentifier, owner: Any?
    ) -> NSView? {
        super.makeView(withIdentifier: identifier, owner: owner)
            ?? RoundedRowView.template(for: identifier)
    }

    override func layout() {
        super.layout()
        stripes.follow(self)
    }

    override func didAdd(_ rowView: NSTableRowView, forRow row: Int) {
        super.didAdd(rowView, forRow: row)
        needsLayout = true
    }

    override func didRemove(_ rowView: NSTableRowView, forRow row: Int) {
        super.didRemove(rowView, forRow: row)
        needsLayout = true
    }
}
