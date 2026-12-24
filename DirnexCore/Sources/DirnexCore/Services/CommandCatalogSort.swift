// The View menu's Sort By commands (PLAN.md §M47 ▸ Slice 2), in a file of their own for the reason
// `CommandCatalogCategories.swift` is: the View category there sits near SwiftLint's `file_length`.
extension CommandCatalog {
    // MARK: - View ▸ Sort By

    /// Titled as whole phrases, since ⌘K and Settings ▸ Shortcuts show them alone. The menu shortens
    /// them to the column's own name under a submenu that says "Sort By" (`SortMenu`).
    ///
    /// No shortcuts: Total Commander's ⌃F3–⌃F6 are the keys macOS moves the keyboard focus with.
    /// Settings ▸ Shortcuts can give any of these one.
    static let sorting: [Command] = [
        Command(
            id: SortCommand.name.rawValue,
            title: "Sort by Name",
            category: .view,
            keywords: ["order", "arrange", "alphabetical", "a-z"]
        ),
        Command(
            id: SortCommand.fileExtension.rawValue,
            title: "Sort by Extension",
            category: .view,
            keywords: ["order", "arrange", "type", "kind", "file type", "suffix"]
        ),
        Command(
            id: SortCommand.size.rawValue,
            title: "Sort by Size",
            category: .view,
            keywords: ["order", "arrange", "largest", "biggest", "smallest"]
        ),
        Command(
            id: SortCommand.date.rawValue,
            title: "Sort by Date",
            category: .view,
            // The date the listing's Date column holds: modified, or last opened in Recents.
            keywords: [
                "order",
                "arrange",
                "modified",
                "last opened",
                "newest",
                "oldest",
                "recent",
                "time"
            ]
        ),
        Command(
            id: SortCommand.ascending.rawValue,
            title: "Sort in Ascending Order",
            category: .view,
            keywords: ["direction", "a to z", "smallest first", "oldest first", "reverse"]
        ),
        Command(
            id: SortCommand.descending.rawValue,
            title: "Sort in Descending Order",
            category: .view,
            keywords: ["direction", "z to a", "largest first", "newest first", "reverse"]
        )
    ]
}
