import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// A pane drawn as a grid (PLAN.md §M47 Slice 4): the command and the tabs that put the grid there, and
/// the keys that reach the pane from it. The view on its own is `GridPaneViewTests` and
/// `GridPaneSurfaceTests`, and a tile `FileTileViewTests`.
@MainActor
@Suite("A pane as a grid", .serialized)
struct PaneGridTests {
    private static let folder = VFSPath.local("/tmp/dirnex-grid")
    private static let other = VFSPath.local("/tmp/dirnex-grid-other")

    private static func entry(
        _ name: String, _ kind: FileEntry.Kind = .file, in folder: VFSPath = folder,
        hidden: Bool = false
    ) -> FileEntry {
        FileEntry(
            path: folder.appending(name), name: name, kind: kind, byteSize: 512,
            modificationDate: Date(timeIntervalSince1970: 1_700_000_000),
            creationDate: Date(timeIntervalSince1970: 1_700_000_000),
            isHidden: hidden, permissions: 0o644, inode: 11
        )
    }

    /// `..` is row 0 in both folders, and the names are in the order they sort in.
    private static let entries = [entry("a folder", .directory)]
        + (1...40).map { entry(String(format: "file %02d.txt", $0)) }
    private static let elsewhere = [entry("only.txt", in: other)]

    private static let backend = Handoff.StubBackend(
        capabilities: [.read, .write, .rename],
        listings: [folder: entries, other: elsewhere, folder.appending("a folder"): []]
    )

    /// Once the active tab's listing is in. The window shrinks to the least a pane may be, one tile
    /// wide, so it is given a size.
    private func settled(_ hosted: WindowedPane) async throws -> WindowedPane {
        hosted.window.setContentSize(NSSize(width: 700, height: 700))
        try await settleUntil { hosted.pane.tabs[hosted.pane.activeTabIndex].hasLoaded }
        hosted.pane.view.layoutSubtreeIfNeeded()
        return hosted
    }

    private func listPane() async throws -> WindowedPane {
        try await settled(
            windowedPane(showing: Self.entries, at: Self.folder, backend: Self.backend)
        )
    }

    private func gridPane() async throws -> WindowedPane {
        let hosted = try await listPane()
        hosted.pane.focusTable()
        try run("view.gridView", in: hosted.pane)
        hosted.pane.view.layoutSubtreeIfNeeded()
        return hosted
    }

    /// Run a command as the menu, ⌘K and AppleScript do: by its selector, from the rows up.
    private func run(_ command: String, in pane: PanelViewController) throws {
        let selector = try #require(CommandBinding.selector(for: command))
        #expect(pane.surface.tryToPerform(selector, with: nil))
    }

    /// Whether `pane` shows a grid: the view in the scroll view, and what everything else is handed.
    private func isGrid(_ pane: PanelViewController) -> Bool {
        let container = pane.view as? PanelContainerView
        let isGrid = pane.scrollView.documentView === pane.gridView
        #expect((pane.surface === pane.gridView) == isGrid)
        #expect(container?.surface === pane.surface)
        #expect((pane.scrollView.documentView === pane.tableView) == !isGrid)
        return isGrid
    }

    private func state(of command: String, in pane: PanelViewController) throws -> NSControl.StateValue {
        let item = NSMenuItem(
            title: "",
            action: CommandBinding.selector(for: command),
            keyEquivalent: ""
        )
        #expect(pane.validateMenuItem(item))
        return item.state
    }

    private func press(_ code: UInt16, _ characters: String, in pane: PanelViewController) throws {
        let isArrow = (123...126).contains(code)
        let event = try PaneKeysTests.Press(
            name: "", code: code, characters: characters,
            flags: isArrow ? [.function, .numericPad] : [], calls: []
        ).event
        pane.surface.keyDown(with: event)
        pane.view.layoutSubtreeIfNeeded()
    }

    // MARK: - Turning it on and off

    @Test("the command turns the list into a grid and back, with the cursor and the keyboard")
    func onAndOff() async throws {
        let hosted = try await listPane()
        let pane = hosted.pane
        pane.focusTable()
        pane.surface.placeCursor(onRow: 30)
        #expect(!isGrid(pane))

        for grid in [true, false, true] {
            try run("view.gridView", in: pane)
            pane.view.layoutSubtreeIfNeeded()
            #expect(isGrid(pane) == grid)
            #expect(try state(of: "view.gridView", in: pane) == (grid ? .on : .off))
            #expect(pane.surface.rowCount == 42)
            #expect(pane.surface.cursorRow == 30)
            #expect(pane.surface.visibleRows.contains(30))
            #expect(hosted.window.firstResponder === pane.surface)
        }
    }

    @Test("a pane without the keyboard is not given it")
    func keepsOutOfTheOtherPane() async throws {
        let hosted = try await listPane()
        hosted.window.makeFirstResponder(nil)
        hosted.pane.toggleGridView(nil)
        #expect(isGrid(hosted.pane))
        #expect(hosted.window.firstResponder === hosted.window)
    }

    @Test("a tree and a grid turn each other off")
    func treeAndGrid() async throws {
        let pane = try await gridPane().pane
        try run("view.treeView", in: pane)
        #expect(!isGrid(pane))
        #expect(pane.panel.isTree)
        #expect(try state(of: "view.gridView", in: pane) == .off)
        try run("view.gridView", in: pane)
        #expect(isGrid(pane))
        #expect(!pane.panel.isTree)
        #expect(try state(of: "view.treeView", in: pane) == .off)
    }

    @Test("the menu bar has the command beside Tree View")
    func inTheMenu() throws {
        let items = MainMenuBuilder.build().items.compactMap(\.submenu).flatMap(\.items)
        let tree = try #require(items.firstIndex {
            $0.action == #selector(PanelViewController.toggleTreeView(_:))
        })
        #expect(items[tree + 1].action == #selector(PanelViewController.toggleGridView(_:)))
    }

    @Test("a grid has no size bars, and the tab's setting is kept for the list")
    func sizeBars() async throws {
        let pane = try await gridPane().pane
        pane.isSizeVisualizationEnabled = true
        #expect(!pane.canShowSizeBars)
        #expect(!pane.areSizeBarsVisible)
        let item = NSMenuItem(
            title: "", action: #selector(PanelViewController.toggleSizeVisualization(_:)),
            keyEquivalent: ""
        )
        #expect(!pane.validateMenuItem(item))
        try run("view.gridView", in: pane)
        #expect(pane.areSizeBarsVisible)
        #expect(pane.isSizeBarColumnInstalled)
    }

    /// The name is kept, as it is when the keyboard goes anywhere else.
    @Test("a name being typed in the list is given to the file, and the grid takes the keyboard")
    func whileRenaming() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: "grid-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("x".utf8).write(to: directory.appending(path: "before.txt"))
        let folder = VFSPath.local(directory.path)
        let hosted = try await settled(windowedPane(
            showing: LocalBackend().listDirectory(at: folder), at: folder, backend: LocalBackend()
        ))
        let pane = hosted.pane
        pane.focusTable()
        pane.surface.placeCursor(onRow: 1)
        pane.reconcileCursorFromTable()
        pane.beginRename()
        try #require(pane.renamingEntryID != nil)
        let editor = try #require(hosted.window.firstResponder as? NSTextView)
        editor.insertText("after", replacementRange: editor.selectedRange())

        pane.toggleGridView(nil)
        #expect(isGrid(pane))
        #expect(pane.renamingEntryID == nil)
        #expect(hosted.window.firstResponder === pane.gridView)
        let renamed = directory.appending(path: "after.txt").path
        try await settleUntil { FileManager.default.fileExists(atPath: renamed) }
        try await settleUntil { pane.gridView.tile(atRow: 1)?.content.name == "after.txt" }
    }

    /// Until a tile's name can be edited (Slice 5): a rename left open would hold back every refresh.
    @Test("F2 on a tile leaves no rename open")
    func renameInAGrid() async throws {
        let pane = try await gridPane().pane
        pane.surface.placeCursor(onRow: 3)
        pane.beginRename()
        #expect(pane.renamingEntryID == nil)
        #expect(!pane.deferRefreshIfRenaming())
    }

    // MARK: - Tabs

    @Test("a new tab is a grid too, and each tab keeps its own shape")
    func tabs() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        pane.addTab()
        _ = try await settled(hosted)
        #expect(isGrid(pane))
        #expect(pane.surface.rowCount == 42)

        try run("view.gridView", in: pane)
        #expect(!isGrid(pane))
        for index in [0, 1, 0] {
            pane.selectTab(at: index)
            pane.view.layoutSubtreeIfNeeded()
            #expect(isGrid(pane) == (index == 0))
            #expect(pane.surface.rowCount == 42)
            #expect(pane.surface.cursorRow >= 0)
            #expect(hosted.window.firstResponder === pane.surface)
        }
    }

    /// The tab's rows are not in yet, and the ones on screen are another tab's.
    @Test("a tab not listed yet takes its shape at once, and shows none of the last tab's files")
    func unlistedTab() async throws {
        let hosted = try await listPane()
        let pane = hosted.pane
        pane.openInNewTab(Self.other, activate: false)
        pane.tabs[1].viewMode = .grid
        pane.selectTab(at: 1)
        #expect(isGrid(pane))
        #expect(pane.surface.rowCount <= 1)
        try await settleUntil { pane.tabs[1].hasLoaded }
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.gridView.nameField(atRow: 1, makeIfNecessary: false)?.stringValue == "only.txt")
    }

    @Test("a tab not listed yet shows none of the files its folder had when the grid was last up")
    func unlistedTabOfTheSameFolder() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        try run("view.gridView", in: pane)
        pane.openInNewTab(Self.folder, activate: false)
        pane.tabs[1].viewMode = .grid
        pane.selectTab(at: 1)
        #expect(isGrid(pane))
        #expect(pane.gridView.rowCount == pane.panel.count + pane.parentRowCount)
        pane.view.layoutSubtreeIfNeeded()
        try await settleUntil { pane.tabs[1].hasLoaded }
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.gridView.tile(atRow: 1)?.content.name == "a folder")
    }

    @Test("a saved grid opens as one, on the file it was left on")
    func restored() async throws {
        // A folder that is there, since a saved tab of one that is gone opens somewhere else.
        let tmp = VFSPath.local("/tmp")
        let files = (1...40).map { Self.entry(String(format: "file %02d.txt", $0), in: tmp) }
        var tab = PersistedTab(path: tmp, sort: .default, columns: nil, viewMode: .grid)
        tab.cursorPath = "file 20.txt"
        let pane = PanelViewController(
            backend: Handoff.StubBackend(listings: [tmp: files]),
            restoration: PersistedPane(tabs: [tab], activeIndex: 0),
            defaultPath: Self.other, restorationKey: nil
        )
        let window = KeyedWindow.make()
        window.contentViewController = pane
        window.setContentSize(NSSize(width: 700, height: 700))
        #expect(isGrid(pane))
        try await settleUntil { pane.tabs[0].hasLoaded }
        pane.view.layoutSubtreeIfNeeded()
        let row = pane.surface.cursorRow
        #expect(
            pane.gridView.nameField(atRow: row, makeIfNecessary: false)?.stringValue == "file 20.txt"
        )
        #expect(pane.surface.visibleRows.contains(row))
    }
}

// MARK: - Keys

extension PaneGridTests {
    @Test("Space marks and moves on, ⌘A marks all, and Esc unmarks")
    func marks() async throws {
        let pane = try await gridPane().pane
        pane.surface.placeCursor(onRow: 2)
        try press(49, " ", in: pane)
        try press(49, " ", in: pane)
        #expect(pane.panel.selectionCount == 2)
        #expect(pane.surface.cursorRow == 4)
        let marked = (0..<6).map { pane.gridView.tile(atRow: $0)?.content.isMarked }
        #expect(marked == [false, false, true, true, false, false])

        pane.gridView.selectAll(nil)
        #expect(pane.panel.selectionCount == 41)
        #expect(pane.surface.cursorRow == 4)
        pane.gridView.cancelOperation(nil)
        #expect(pane.panel.selectionCount == 0)
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.gridView.tile(atRow: 2)?.content.isMarked == false)
    }

    @Test("typing filters the tiles and Backspace takes a letter back, on the same file")
    func filtering() async throws {
        let pane = try await gridPane().pane
        pane.surface.placeCursor(onRow: 13)
        for letter in ["1", "2"] { try press(18, letter, in: pane) }
        // `..` and the one file left.
        #expect(pane.surface.rowCount == 2)
        #expect(pane.surface.cursorRow == 1)
        #expect(
            pane.gridView.nameField(atRow: 1, makeIfNecessary: false)?.stringValue == "file 12.txt"
        )
        try press(51, "\u{7F}", in: pane)
        #expect(pane.surface.rowCount == 14)
        pane.gridView.cancelOperation(nil)
        #expect(pane.surface.cursorRow == 13)
        #expect(pane.surface.visibleRows.contains(13))
    }

    @Test("Return opens the folder under the cursor, and ⌫ comes back to it")
    func opening() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        pane.surface.placeCursor(onRow: 1)
        try press(36, "\r", in: pane)
        try await settleUntil { pane.panel.path == Self.folder.appending("a folder") }
        #expect(isGrid(pane))
        #expect(pane.surface.rowCount == 1)
        #expect(pane.surface.cursorRow == 0)
        try press(51, "\u{7F}", in: pane)
        try await settleUntil { pane.panel.path == Self.folder }
        #expect(pane.surface.cursorRow == 1)
        #expect(hosted.window.firstResponder === pane.gridView)
    }

    @Test("an arrow moves the pane's own cursor, which is what a command acts on")
    func theModelFollows() async throws {
        let pane = try await gridPane().pane
        pane.surface.placeCursor(onRow: 1)
        #expect(pane.panel.currentEntry?.name == "a folder")
        try press(124, "\u{F703}", in: pane)
        #expect(pane.panel.currentEntry?.name == "file 01.txt")
        try press(125, "\u{F701}", in: pane)
        #expect(pane.panel.cursor == 1 + pane.gridView.geometry.columns)
        try press(115, "\u{F729}", in: pane)
        #expect(pane.cursorOnParentRow)
    }
}
