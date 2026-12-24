import AppKit

/// The table's answers to what a pane asks of the view drawing its rows. `rect(ofRow:)` and
/// `scrollRowToVisible(_:)` are `NSTableView`'s own.
extension FileTableView: PaneSurface {
    var rowCount: Int { numberOfRows }

    var cursorRow: Int { selectedRow }

    func placeCursor(onRow row: Int?) {
        if let row {
            selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else {
            deselectAll(nil)
        }
    }

    var pageStep: Int { max(visibleRows.count - 1, 1) }

    /// This drops the table's selection, which *is* the visible cursor (NOTES.md ▸ AppKit).
    func reloadRows() {
        reloadData()
    }

    func reloadRow(_ row: Int) {
        guard row >= 0, row < numberOfRows else { return }
        reloadData(
            forRowIndexes: IndexSet(integer: row),
            columnIndexes: IndexSet(integersIn: 0..<numberOfColumns)
        )
    }

    var visibleRows: Range<Int> { Range(rows(in: visibleRect)) ?? 0..<0 }

    var iconSize: CGFloat { AppPreferences.shared.rowDensity.iconSize }

    func iconView(atRow row: Int) -> NSImageView? {
        nameCell(atRow: row, makeIfNecessary: false)?.imageView
    }

    func nameField(atRow row: Int, makeIfNecessary: Bool) -> NSTextField? {
        nameCell(atRow: row, makeIfNecessary: makeIfNecessary)?.textField
    }

    /// The Name column is found each time, since a tab's saved layout can have moved it.
    private func nameCell(atRow row: Int, makeIfNecessary: Bool) -> NSTableCellView? {
        let column = column(
            withIdentifier: NSUserInterfaceItemIdentifier(PanelViewController.Column.name.rawValue)
        )
        guard column >= 0, row >= 0, row < numberOfRows else { return nil }
        return view(atColumn: column, row: row, makeIfNecessary: makeIfNecessary) as? NSTableCellView
    }
}
