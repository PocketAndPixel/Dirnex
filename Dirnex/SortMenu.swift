import AppKit
import DirnexCore

/// View ▸ Sort By (PLAN.md §M47 ▸ Slice 2).
///
/// Its items are registry commands like the rest of the menu bar, with a shorter title: ⌘K and
/// Settings ▸ Shortcuts show "Sort by Size" alone, while here the submenu has said "Sort By" already.
/// The keys take the names of the columns they sort, so the menu and the header cannot come to call
/// one thing by two names.
@MainActor
enum SortMenu {
    static func menuItem(bindings: KeyBindingStore) -> NSMenuItem {
        let title = String(
            localized: "Sort By",
            comment: "View-menu submenu: its items are the column names Name, Extension, Size and Date Modified."
        )
        let menu = NSMenu(title: title)
        for command in SortCommand.allCases {
            guard let item = MainMenuBuilder.commandItem(for: command.rawValue, bindings: bindings) else {
                continue
            }
            item.title = Self.title(of: command, in: .modified)
            if command == .ascending { menu.addItem(.separator()) }
            menu.addItem(item)
        }
        let menuItem = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        menuItem.submenu = menu
        return menuItem
    }

    /// The sort command `item` runs, or `nil` for any other item.
    static func command(for item: NSMenuItem) -> SortCommand? {
        guard let action = item.action else { return nil }
        return SortCommand.allCases.first { CommandBinding.selector(for: $0.rawValue) == action }
    }

    /// What the submenu calls `command` over a listing whose Date column holds `date`.
    static func title(of command: SortCommand, in date: ListingDate) -> String {
        switch command {
        case .name: PanelViewController.Column.name.title
        case .size: PanelViewController.Column.size.title
        case .date: PanelViewController.Column.date.title(in: date)
        case .fileExtension:
            String(
                localized: "Extension",
                comment: "View ▸ Sort By item: order the files by filename extension."
            )
        case .ascending:
            String(
                localized: "Ascending",
                comment: "View ▸ Sort By item: sort from A to Z, smallest or oldest first."
            )
        case .descending:
            String(
                localized: "Descending",
                comment: "View ▸ Sort By item: sort from Z to A, largest or newest first."
            )
        }
    }
}
