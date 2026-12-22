import AppKit

/// The table column the size bars are drawn in: put in, taken out, and paid for out of Name. What the
/// bars say, and when the folders behind them are walked, is `PanelViewController+SizeViz`.
extension PanelViewController {
    /// Install or remove the bar column to match the mode.
    func updateSizeBarColumn() {
        setSizeBarColumnInstalled(areSizeBarsVisible)
    }

    var isSizeBarColumnInstalled: Bool {
        tableView.column(withIdentifier: NSUserInterfaceItemIdentifier(Column.sizeBar.rawValue)) >= 0
    }

    /// What the column costs the table: its width **plus one intercell spacing**, which
    /// `NSTableView` adds per column — 17 pt at this table's `.plain` style, not the 2–3 pt the name
    /// suggests. Read live rather than hardcoded, the same trap `gitColumnFootprint` documents.
    var sizeBarColumnFootprint: CGFloat {
        Column.sizeBar.defaultWidth + tableView.intercellSpacing.width
    }

    /// Add or remove the bar column, **paid for out of the Name column** — never added on top of the
    /// table, which would shove Size and Date sideways every time the mode flipped. Name is the right
    /// column to charge because it is already the one that absorbs slack
    /// (`firstColumnOnlyAutoresizingStyle`). This is a bigger bite than the Git gutter's 20 pt, and
    /// it is meant to be: the user asked for a chart, and `NSTableColumn` clamps at Name's own
    /// `minWidth` so a narrow pane keeps a legible filename regardless.
    func setSizeBarColumnInstalled(_ installed: Bool) {
        let identifier = NSUserInterfaceItemIdentifier(Column.sizeBar.rawValue)
        let existing = tableView.column(withIdentifier: identifier)
        guard installed != (existing >= 0) else { return }
        // Adding or removing a column posts the same resize/move notifications a user's header drag
        // does. Without this guard, toggling the mode would be recorded as the user having
        // rearranged their columns — and persisted.
        let wasApplyingLayout = isApplyingColumnLayout
        isApplyingColumnLayout = true
        defer { isApplyingColumnLayout = wasApplyingLayout }
        // Name's charge is clamped at its `minWidth`, so the refund can overshoot the pane.
        defer { fitNameColumnToPane() }

        guard installed else {
            tableView.removeTableColumn(tableView.tableColumns[existing])
            resizeNameColumn(by: sizeBarColumnFootprint)
            return
        }
        resizeNameColumn(by: -sizeBarColumnFootprint)
        let column = NSTableColumn(identifier: identifier)
        column.title = Column.sizeBar.title
        column.headerToolTip = String(
            localized: "Share of this folder",
            comment: "Tooltip on the size-bar column header: each row's share of the folder's total size."
        )
        column.width = Column.sizeBar.defaultWidth
        column.minWidth = Column.sizeBar.minWidth
        tableView.addTableColumn(column)
        // Immediately after Size, where the bar reads as a picture *of* the number beside it. That
        // adjacency is the whole reason the core measures logical bytes rather than ncdu's allocated
        // ones: a bar twice its neighbor's beside a size column reading smaller is incoherent.
        let sizeIdentifier = NSUserInterfaceItemIdentifier(Column.size.rawValue)
        let sizeIndex = tableView.column(withIdentifier: sizeIdentifier)
        guard sizeIndex >= 0 else { return }
        tableView.moveColumn(tableView.tableColumns.count - 1, toColumn: sizeIndex + 1)
    }
}
