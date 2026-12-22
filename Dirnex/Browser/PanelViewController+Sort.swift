import AppKit
import DirnexCore

/// An order the user picked for a tab whose rows are not in it yet, and the listing it was picked for.
struct RequestedSort: Equatable {
    let sort: FileSort
    let path: VFSPath
}

/// How a pane's rows are ordered: the View menu's Sort By commands (PLAN.md §M47 ▸ Slice 2) and the
/// list's column headers, which are two ways to ask for the same thing.
///
/// A sort runs off the main thread, since a folder of 100 000 files takes over half a second, so what
/// the pane was asked for and what its rows are in differ for a moment. ``currentSort`` is the first.
/// Everything that picks the next order starts from it, or Sort by Size and then Sort in Descending
/// Order from a script would turn around the order the list was in before both.
extension PanelViewController {
    /// The order this pane is in, or on its way to.
    var currentSort: FileSort {
        guard let requested = tabs[activeTabIndex].requestedSort,
              requested.path == panel.path else { return panel.model.sort }
        return requested.sort
    }

    /// Put the listing on screen in `sort`, keep the cursor on its row, and save it with the tab.
    func sortRows(by sort: FileSort) {
        guard sort != currentSort else { return }
        tabs[activeTabIndex].requestedSort = RequestedSort(sort: sort, path: panel.path)
        landRequestedSort()
    }

    /// Carry out the order the tab was asked for, if it still owes one. Run again when an inline rename
    /// ends, which is what a sort waits for: a reload under an open name field drops what was typed.
    func landRequestedSort() {
        let tab = tabs[activeTabIndex]
        guard let requested = tab.requestedSort else { return }
        let listing = panel.model.listing
        let showHidden = panel.model.showHidden
        let sizes = panel.model.directorySizes
        Task {
            let model = await DirectoryLoader.sorted(
                listing, sort: requested.sort, showHidden: showHidden, directorySizes: sizes
            )
            // A later pick has its own turn coming.
            guard tab.requestedSort == requested else { return }
            guard tabs[activeTabIndex] === tab, panel.path == requested.path else {
                tab.requestedSort = nil
                return
            }
            if deferRefreshIfRenaming() { return }
            // A re-list that landed meanwhile brought the order with it (`installSortedModel`), and its
            // rows are newer than the ones sorted here. A row changed in place, as a rename in a search
            // listing is, did not, so what is on screen now is sorted instead.
            if panel.model.sort != requested.sort {
                guard panel.model.listing == listing, panel.model.showHidden == showHidden else {
                    landRequestedSort()
                    return
                }
                reconcileCursorFromTable()
                installSortedModel(model)
            }
            tab.requestedSort = nil
            // Which moves the sort indicator too (`updateColumnHeaders`).
            reloadEverything()
            // Sort is per-tab and persisted (PLAN.md §M1).
            persistState()
        }
    }

    // MARK: - Commands

    // One method each, and not one reading a tag off its sender: ⌘K, AppleScript and Shortcuts send a
    // command's selector with no menu item behind it.

    @objc func sortByName(_ sender: Any?) { runSort(.name) }
    @objc func sortByExtension(_ sender: Any?) { runSort(.fileExtension) }
    @objc func sortBySize(_ sender: Any?) { runSort(.size) }
    @objc func sortByDate(_ sender: Any?) { runSort(.date) }
    @objc func sortAscending(_ sender: Any?) { runSort(.ascending) }
    @objc func sortDescending(_ sender: Any?) { runSort(.descending) }

    private func runSort(_ command: SortCommand) {
        sortRows(by: command.applied(to: currentSort))
    }

    /// Tick the order the pane is in. Never gray: every listing a pane shows can be sorted, as every
    /// one of its headers can be clicked. `nil` for an item that is not one of these.
    func validateSortItem(_ menuItem: NSMenuItem) -> Bool? {
        guard let command = SortMenu.command(for: menuItem) else { return nil }
        menuItem.state = command.isCurrent(in: currentSort) ? .on : .off
        // The date a list is sorted by is the one its Date column holds, which in Recents is when each
        // file was last opened, so the item takes that column's name.
        menuItem.title = SortMenu.title(of: command, in: ListingDate(listing: panel.path))
        return true
    }
}
