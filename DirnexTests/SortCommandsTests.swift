import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// View ▸ Sort By in a pane (PLAN.md §M47 ▸ Slice 2): the menu, the ticks, the list's header, and what
/// happens when a second pick or a re-list lands while a sort is still running.
///
/// What each command does to an order is the core's (`SortCommandTests`). Titles are compared with what
/// the app would draw, never with English, since this target runs in whatever language Dirnex is set to.
@MainActor
@Suite("Sort By, in a pane", .serialized)
struct SortCommandsTests {
    private static let folder = VFSPath.local("/tmp/dirnex-sort")
    private static let other = VFSPath.local("/tmp/dirnex-sort-other")

    private static func file(
        _ name: String, size: Int64, modified: TimeInterval, in folder: VFSPath = folder
    ) -> FileEntry {
        FileEntry(
            path: folder.appending(name),
            name: name,
            kind: .file,
            byteSize: size,
            modificationDate: Date(timeIntervalSince1970: modified),
            creationDate: Date(timeIntervalSince1970: modified),
            isHidden: false,
            permissions: 0o644,
            inode: 11
        )
    }

    /// Four orders that all differ: by name a b c, by extension c a b, by size b c a, by date c b a.
    private static let files = [
        file("a.txt", size: 30, modified: 3000),
        file("b.zip", size: 10, modified: 2000),
        file("c.gif", size: 20, modified: 1000)
    ]
    private static let elsewhere = [
        file("big.txt", size: 9, modified: 1, in: other),
        file("small.txt", size: 1, modified: 2, in: other)
    ]

    /// A pane in a window, standing on `folder`, with its first listing landed.
    private func makePane() async throws -> PanelViewController {
        let backend = Handoff.StubBackend(
            listings: [Self.folder: Self.files, Self.other: Self.elsewhere]
        )
        let pane = windowedPane(showing: Self.files, at: Self.folder, backend: backend).pane
        try await settleUntil { pane.tabs[0].hasLoaded }
        return pane
    }

    private func names(_ pane: PanelViewController) -> [String] {
        pane.panel.displayedEntries.map(\.name)
    }

    /// Run a command as the menu, ⌘K and AppleScript all do: by its selector, from the file list up.
    private func run(_ command: SortCommand, in pane: PanelViewController) throws {
        let selector = try #require(CommandBinding.selector(for: command.rawValue))
        #expect(pane.tableView.tryToPerform(selector, with: nil))
    }

    private func settle(_ pane: PanelViewController) async throws {
        try await settleUntil { pane.tabs[pane.activeTabIndex].requestedSort == nil }
    }

    /// The column carrying the header's arrow, and which way it points.
    private func arrow(
        _ pane: PanelViewController
    ) -> (column: PanelViewController.Column, ascending: Bool)? {
        for tableColumn in pane.tableView.tableColumns {
            guard let column = PanelViewController.Column(rawValue: tableColumn.identifier.rawValue),
                  let image = pane.tableView.indicatorImage(in: tableColumn) else { continue }
            return (column, image == NSImage(named: "NSAscendingSortIndicator"))
        }
        return nil
    }

    /// The Sort By submenu of the menu bar as it is built, so an item that is well formed and in no
    /// menu would fail here.
    private func sortMenu() throws -> NSMenu {
        let view = try #require(MainMenuBuilder.build().items.compactMap(\.submenu).first { menu in
            menu.items.contains { $0.action == #selector(PanelViewController.toggleTreeView(_:)) }
        })
        return try #require(view.items.compactMap(\.submenu).first { menu in
            menu.items.contains { SortMenu.command(for: $0) != nil }
        })
    }

    /// What the menu ticks over `pane`, after asking it as AppKit does before drawing the menu.
    private func ticked(_ pane: PanelViewController) throws -> [SortCommand] {
        try sortMenu().items.filter { !$0.isSeparatorItem }.compactMap { item in
            #expect(pane.validateMenuItem(item))
            return item.state == .on ? SortMenu.command(for: item) : nil
        }
    }

    // MARK: - The menu

    @Test("the submenu holds the keys under their columns' names, and the direction apart from them")
    func theMenu() throws {
        let items = try sortMenu().items
        #expect(items.map { SortMenu.command(for: $0) } == [
            .name, .fileExtension, .size, .date, nil, .ascending, .descending
        ])
        #expect(items[4].isSeparatorItem)
        #expect(items[0].title == PanelViewController.Column.name.title)
        #expect(items[2].title == PanelViewController.Column.size.title)
        #expect(items[3].title == PanelViewController.Column.date.title)
        // Short here, and whole where they stand alone.
        for item in items where !item.isSeparatorItem {
            let command = try #require(SortMenu.command(for: item))
            #expect(item.title != LocalizedCatalog.command(for: command.rawValue)?.title)
        }
    }

    // MARK: - Sorting

    @Test("each key sorts the list, moves the header's arrow and takes the tick", arguments: [
        (SortCommand.fileExtension, ["c.gif", "a.txt", "b.zip"]),
        (.size, ["b.zip", "c.gif", "a.txt"]),
        (.date, ["c.gif", "b.zip", "a.txt"])
    ])
    func eachKeySorts(command: SortCommand, expected: [String]) async throws {
        let pane = try await makePane()
        #expect(names(pane) == ["a.txt", "b.zip", "c.gif"])
        #expect(try ticked(pane) == [.name, .ascending])

        try run(command, in: pane)
        try await settle(pane)
        #expect(names(pane) == expected)
        #expect(try ticked(pane) == [command, .ascending])
        // The list has no Extension column, so there is nowhere for the arrow then.
        #expect(arrow(pane)?.column.sortKey == (command == .fileExtension ? nil : command.key))

        try run(.descending, in: pane)
        try await settle(pane)
        #expect(names(pane) == expected.reversed())
        #expect(try ticked(pane) == [command, .descending])
        #expect(arrow(pane)?.ascending == (command == .fileExtension ? nil : false))
    }

    @Test("the cursor stays on its file")
    func theCursorStays() async throws {
        let pane = try await makePane()
        pane.panel.moveCursor(to: 0)
        pane.cursorOnParentRow = false
        pane.syncCursorToTable()
        try run(.size, in: pane)
        try await settle(pane)
        #expect(pane.panel.currentEntry?.name == "a.txt")
        #expect(pane.tableView.selectedRow == pane.row(forEntryIndex: 2))
    }

    @Test("a header's click and its command are one thing")
    func theHeader() async throws {
        let pane = try await makePane()
        let size = try #require(pane.tableView.tableColumns.first {
            $0.identifier.rawValue == PanelViewController.Column.size.rawValue
        })
        pane.tableView(pane.tableView, didClick: size)
        try await settle(pane)
        #expect(try ticked(pane) == [.size, .ascending])
        try run(.size, in: pane)
        try await settle(pane)
        #expect(names(pane) == ["a.txt", "c.gif", "b.zip"])
        pane.tableView(pane.tableView, didClick: size)
        try await settle(pane)
        #expect(names(pane) == ["b.zip", "c.gif", "a.txt"])
        // And down again: a header that only ever sorts up passes everything above.
        pane.tableView(pane.tableView, didClick: size)
        try await settle(pane)
        #expect(names(pane) == ["a.txt", "c.gif", "b.zip"])
    }

    @Test("over Recents the date item is Last Opened, as the column is")
    func recentsDate() async throws {
        let pane = try await makePane()
        let item = try #require(try sortMenu().items.first { SortMenu.command(for: $0) == .date })
        pane.landResults(
            Self.files,
            as: .init(
                pathSummary: PanelViewController.ResultsPresentation.recentsIdentity,
                sort: RecentsQuery.resultSort,
                query: nil,
                scope: nil,
                title: "Recents"
            ),
            over: pane.resultsTarget(inNewTab: false)
        )
        #expect(pane.validateMenuItem(item))
        #expect(item.title == PanelViewController.Column.lastOpenedTitle)
        #expect(try ticked(pane) == [.date, .descending])
    }
}
