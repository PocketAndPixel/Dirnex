import AppKit
import DirnexCore

/// The table a file pane's list and tree are drawn in: its setup, and its `NSTableView` data source
/// and delegate, which are row count, cell rendering, the cursor's report, and header-click sorting. Row⇄entry mapping accounts
/// for the synthetic `..` row via the helpers in `PanelViewController+ParentRow`.
extension PanelViewController: NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        panel.count + parentRowCount
    }
}

extension PanelViewController: NSTableViewDelegate {
    /// Every row, so the cursor's background can be a color the user chose (PLAN.md §M15 Slice 2).
    /// Supplied unconditionally — `PanelRowView` hands an untouched palette straight back to `super`
    /// — so there is never a pool of one kind of row view to reconcile with the other; see the type
    /// for the probe that makes that identical rather than merely equivalent.
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("panelRow")
        let view: PanelRowView
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? PanelRowView {
            view = reused
        } else {
            view = PanelRowView()
            view.identifier = identifier
        }
        view.cursorColor = AppPreferences.shared.palette.cursor
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let tableColumn,
              let column = Column(rawValue: tableColumn.identifier.rawValue) else { return nil }

        // The bar column first, and *including* its `..` row: it has no text field at all, so it
        // gets a cell of its own rather than a `FileCellView` (which is built around one — mark
        // styling, the hidden dim, the F2 editor). Handled ahead of `parentRowCell` because
        // `makeView(withIdentifier:)` recycles by identifier: letting two classes share the bar
        // column's identifier would hand each cast the other's cell.
        if column == .sizeBar { return sizeBarCell(
            forRow: row,
            in: tableView,
            identifier: tableColumn.identifier
        ) }
        if isParentRow(row) { return parentRowCell(for: column, in: tableView) }
        guard let index = entryIndex(forRow: row),
              let entry = panel.displayedEntry(at: index) else { return nil }

        let cell = tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? FileCellView
            ?? FileCellView(showsImage: column == .name, identifier: tableColumn.identifier)

        cell.marked = panel.isMarked(entry)
        cell.dimmed = entry.isHidden
        // The file-type rule (PLAN.md §M15 Slice 3), on every column: Total Commander colors the
        // whole row. Git no longer competes with it — its letter is a badge with a color of its
        // own rather than a colored cell.
        cell.typeColor = typeColor(for: entry)
        // Set on every render, not only when the preference changes: a recycled cell was built at
        // whatever density was current when it was made (PLAN.md §M15; see `FileCellView.density`).
        cell.density = AppPreferences.shared.rowDensity
        // Same reason, and it must be in hand *before* `applyStyle` below — and before the cursor
        // lands on this row and drives `applyStyle` again from `backgroundStyle`.
        cell.palette = AppPreferences.shared.palette
        switch column {
        case .name:
            // An app-library row in the merged iCloud listing wears the app's own icon (PLAN.md §M9);
            // everything else is `RowIcon`'s choice, a placeholder until a loaded image is in.
            applyRowIcon(to: cell.imageView, for: entry)
            // A control character in a name breaks even a single-line label onto a second line the
            // row cannot show (`Icon\r`, a folder's custom icon), so it draws as its picture
            // instead. Inline rename reads this text back, and compares it in this form.
            cell.textField?.stringValue = FileNameDisplay.visible(entry.name)
            cell.textField?.alignment = .natural
            // A share's comment rides after its name rather than in a column of its own: Size and
            // Date stay where they are, and the tab's columns never change shape with the listing.
            cell.comment = entry.comment
            // Finder tags, the cloud badge and Git's status letter all ride at the name's right
            // edge (PLAN.md §M6) — none of them a column of their own, in Finder's order for the
            // two it has: dots first, then the cloud, with Git outermost.
            cell.tags = tags(for: entry)
            cell.syncStatus = syncStatus(for: entry)
            cell.gitStatus = gitStatus(for: entry)
            // The tree's indentation and disclosure triangle (PLAN.md §M15 Slice 4), reset per
            // render on the name cell — a recycled cell may have last drawn a different depth (or a
            // list-mode row). A no-op visually in list mode: `isTreeRow == false` keeps the shipped
            // inset.
            applyTreeLayout(to: cell, entry: entry, entryIndex: index)
        case .size:
            // `panel.computedSize` reads the drawing surface, so a directory sized at any tree level
            // shows its total here, not just the root's rows.
            let sizeState = directorySizeState(for: entry)
            cell.textField?.stringValue = FileFormatting.sizeString(
                for: entry,
                computedSize: panel.computedSize(of: entry),
                state: sizeState
            )
            cell.textField?.alignment = .right
            // Assigned on every render, `nil` included: this cell comes out of the same reuse pool
            // as every other size cell, so a tooltip set once and only cleared conditionally would
            // ride a recycled cell onto an unrelated row (docs/NOTES.md ▸ AppKit).
            cell.toolTip = FileFormatting.sizeToolTip(for: entry, state: sizeState)
        case .date:
            cell.textField?.stringValue = FileFormatting.dateString(
                for: entry,
                in: ListingDate(listing: panel.path)
            )
            cell.textField?.alignment = .natural
        case .sizeBar:
            // Handled above — it isn't a `FileCellView` at all.
            break
        }
        cell.applyStyle()
        // Inline rename (F2): the name cell for the entry being renamed becomes an
        // editable field; any reused name cell reverts to a label. Done after
        // `applyStyle` so the editable box wins over the mark's styling.
        if column == .name {
            if renamingEntryID == entry.path {
                cell.beginNameEditing(delegate: self)
            } else {
                cell.endNameEditing()
            }
        }
        return cell
    }

    /// The bar column's cell for any row, `..` included.
    ///
    /// **The `..` row never has a bar**, and not merely because it would look odd: it is synthesized
    /// by the app, `Panel` has never heard of it, and so the core's projection has no entry to ask
    /// about. It is also not a sibling — it is the folder *containing* every row here, so a share of
    /// this directory is meaningless for it.
    private func sizeBarCell(
        forRow row: Int,
        in tableView: NSTableView,
        identifier: NSUserInterfaceItemIdentifier
    ) -> NSView {
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? SizeBarCellView
            ?? SizeBarCellView(identifier: identifier)
        // The bar, its track and its percentage are the other fill that has to survive the cursor's
        // background (PLAN.md §M15 Slice 2) — derived from the same color the text is.
        cell.barView.emphasizedInk = AppPreferences.shared.palette.cursorForeground
        cell.barView.displayMode = AppPreferences.shared.sizeVizDisplayMode
        guard !isParentRow(row), let index = entryIndex(forRow: row),
              let entry = panel.displayedEntry(at: index) else {
            cell.dimmed = false
            cell.barView.bar = nil
            return cell
        }
        cell.dimmed = entry.isHidden
        cell.barView.bar = sizeBar(for: entry)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        paneSurfaceCursorDidMove(tableView)
    }

    /// The table's own double-click action, which carries the row on the table rather than with it.
    @objc func handleDoubleClick() {
        paneSurface(tableView, didDoubleClickRow: tableView.clickedRow)
    }

    func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        // An unsortable column has no header behavior — clicking it does nothing rather than
        // silently re-sorting by whatever was last picked.
        guard let column = Column(rawValue: tableColumn.identifier.rawValue),
              let sortKey = column.sortKey else { return }
        var sort = panel.model.sort
        if sort.key == sortKey {
            sort.ascending.toggle()
        } else {
            sort = FileSort(key: sortKey, ascending: true)
        }
        // Re-sort the current listing off the main thread (PLAN.md §M7 perf pass) — re-ordering a
        // 100k directory is the same ~350 ms sort as opening one and must not freeze the header
        // click. Guarded on `loadToken` so a navigation started before it lands wins.
        let token = loadToken
        let listing = panel.model.listing
        let showHidden = panel.model.showHidden
        let sizes = panel.model.directorySizes
        Task {
            let model = await DirectoryLoader.sorted(
                listing, sort: sort, showHidden: showHidden, directorySizes: sizes
            )
            guard token == loadToken, panel.path == listing.path else { return }
            if deferRefreshIfRenaming() { return }
            reconcileCursorFromTable()
            installSortedModel(model)
            // Which moves the sort indicator too (`updateColumnHeaders`).
            reloadEverything()
            // Sort is per-tab and persisted (PLAN.md §M1).
            persistState()
        }
    }
}

// MARK: - Setup

extension PanelViewController {
    func configureTable() {
        // A contextual column (the size bar) is installed by the code that owns its condition, not
        // here — at setup nothing is known about the mode or the directory yet.
        for column in Column.allCases where !column.isContextual {
            let tableColumn = NSTableColumn(
                identifier: NSUserInterfaceItemIdentifier(column.rawValue)
            )
            tableColumn.title = column.title
            tableColumn.width = column.defaultWidth
            tableColumn.minWidth = column.minWidth
            tableView.addTableColumn(tableColumn)
        }

        tableView.style = .plain
        // Only the Name column absorbs slack as the pane resizes; Size and Date keep their
        // set widths so they never scroll off-screen when a pane is narrow.
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        // The cell centers its icon/text vertically; the system default height leaves it cramped,
        // so give each row a little vertical breathing room above and below. How much is the
        // app-wide `rowDensity` (PLAN.md §M15) — `.regular` is the 22 pt this was hardcoded to.
        tableView.rowSizeStyle = .custom
        tableView.rowHeight = AppPreferences.shared.rowDensity.rowHeight
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = true
        tableView.allowsColumnSelection = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.inputDelegate = self
        tableView.target = self
        tableView.doubleAction = #selector(handleDoubleClick)
        configureDragging()
        observeColumnLayoutChanges()
        updateColumnHeaders()
    }
}

// MARK: - The `..` row's cells

extension PanelViewController {
    /// Build the cell for the `..` row: an up-to-the-folder label with no size or date,
    /// never marked.
    func parentRowCell(for column: Column, in tableView: NSTableView) -> FileCellView {
        let identifier = NSUserInterfaceItemIdentifier(column.rawValue)
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? FileCellView
            ?? FileCellView(showsImage: column == .name, identifier: identifier)
        cell.marked = false
        cell.dimmed = false
        // No tag dots, no cloud badge, no Git letter: `..` is not an entry, so there is nothing to
        // report about it. Cleared rather than left alone because this cell comes out of the *same*
        // reuse pool as the real name cells — `makeView(withIdentifier:)` keys on the column — so a
        // tagged file scrolled off the top would otherwise lend the way out of the folder its dots.
        // Only reachable by scrolling: a `reloadData` empties the pool (see `FileCellView.density`),
        // which is why it survived until a third badge made it worth looking for.
        cell.clearBadges()
        // Never type-colored (PLAN.md §M15 Slice 3), for the same reason it never carries a size
        // bar: `..` is a way out, not an entry. `Panel` has never heard of it, so there is nothing to
        // match a rule against — and a `*` rule painting the way out of the folder would be reading
        // the row as a file called "..".
        cell.typeColor = nil
        // Like every other row: a recycled cell carries the density and palette it was built at
        // (PLAN.md §M15). `..` is never marked, but it *can* be the cursor, so it needs the derived
        // foreground as much as any other row.
        cell.density = AppPreferences.shared.rowDensity
        cell.palette = AppPreferences.shared.palette
        // In tree mode `..` reserves the disclosure slot with no triangle, so its icon lines up with
        // the depth-0 rows below it; in list mode `isTreeRow == false` keeps the shipped inset. It
        // can never be expanded, so it never carries a triangle or a toggle. Reset on every render —
        // this cell is recycled from real tree rows that did carry both.
        cell.isTreeRow = panel.isTree
        cell.treeDepth = 0
        cell.treeDisclosure = nil
        // Depth 0 draws no indent guide, and a recycled cell arrives carrying whichever level it
        // last drew as active — the same reuse-pool trap `clearBadges` above exists for.
        cell.activeTreeGuideLevel = nil
        cell.onDisclosureToggle = nil
        cell.applyTreeLayout()
        // Recycled from real rows, a share's among them, whose comment would follow the name.
        cell.comment = nil
        switch column {
        case .name:
            cell.imageView?.image = FileIconProvider.parentIcon
            cell.textField?.stringValue = ".."
            cell.textField?.alignment = .natural
        // `..` is a way out, not a file: it has no size and no date.
        case .size, .date:
            cell.textField?.stringValue = ""
        // Unreachable: the bar column is answered by `sizeBarCell` before the parent row is ever
        // considered, because its cell is not a `FileCellView`. Listed for exhaustiveness.
        case .sizeBar:
            cell.textField?.stringValue = ""
        }
        // The same pool again: a name cell that held a rename field is still an editable box until
        // something closes it, and `applyStyle` would keep the field's look on the way out.
        cell.endNameEditing()
        cell.applyStyle()
        return cell
    }
}
