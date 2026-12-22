extension FileSort {
    /// This order after picking `key`: the other direction when the list is in that order already, and
    /// ascending otherwise. A column header's click, and the View menu's Sort By ▸ Name and its
    /// siblings, both mean this, so clicking Size twice and running Sort by Size twice agree.
    public func picking(_ key: Key) -> FileSort {
        var picked = self
        picked.ascending = self.key == key ? !ascending : true
        picked.key = key
        return picked
    }
}

/// The commands that order a pane (PLAN.md §M47 ▸ Slice 2), each one's raw value its id in
/// ``CommandCatalog``.
///
/// What a command does to a sort, and whether a list is in its order already, are here, so the menu's
/// ticks, ⌘K and a key bound in Settings cannot come to mean different things.
public enum SortCommand: String, Sendable, CaseIterable {
    case name = "view.sortByName"
    case fileExtension = "view.sortByExtension"
    case size = "view.sortBySize"
    case date = "view.sortByDate"
    case ascending = "view.sortAscending"
    case descending = "view.sortDescending"

    /// What the command orders by, or `nil` for the two that only set the direction.
    public var key: FileSort.Key? {
        switch self {
        case .name: .name
        case .fileExtension: .fileExtension
        case .size: .size
        case .date: .modified
        case .ascending, .descending: nil
        }
    }

    /// `sort` after the command. Picking the key a list is in turns it around (``FileSort/picking(_:)``),
    /// while the two directions say which way and do nothing to a list that already goes that way. So a
    /// script that needs one order whatever the list was in runs a key and then a direction.
    public func applied(to sort: FileSort) -> FileSort {
        if let key { return sort.picking(key) }
        var turned = sort
        turned.ascending = self == .ascending
        return turned
    }

    /// Whether a list in `sort` is in this command's order, which is what its menu item's tick says.
    /// Two are true of any list: its key and its direction.
    public func isCurrent(in sort: FileSort) -> Bool {
        if let key { return sort.key == key }
        return sort.ascending == (self == .ascending)
    }
}
