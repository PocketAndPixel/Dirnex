import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// A pane in Brief view (PLAN.md §M47 Slice 8): the command, the tabs, and the width its columns get from
/// the folder. What the keys, F2 and a drag come to in the pane is the grid's (`PaneGridTests`), and the
/// view on its own `BriefPaneSurfaceTests`.
@MainActor
@Suite("A pane in Brief view", .serialized)
struct PaneBriefTests {
    private static let folder = VFSPath.local("/tmp/dirnex-brief")
    private static let other = VFSPath.local("/tmp/dirnex-brief-other")
    private static let longest = "a file with a name longer than the others.txt"

    private static func entry(
        _ name: String, _ kind: FileEntry.Kind = .file, in folder: VFSPath = folder,
        hidden: Bool = false
    ) -> FileEntry {
        PaneGridTests.entry(name, kind, in: folder, hidden: hidden)
    }

    /// `..` is row 0, the folder row 1 and the file with the longest name row 2.
    private static let entries = [entry("a folder", .directory), entry(longest)]
        + (1...200).map { entry(String(format: "file %03d.txt", $0)) }

    private static let backend = Handoff.StubBackend(
        capabilities: [.read, .write, .rename],
        listings: [
            folder: entries, other: [entry("only.txt", in: other)], folder.appending("a folder"): []
        ]
    )

    private let grids = PaneGridTests()

    private func listPane(_ entries: [FileEntry] = entries) async throws -> WindowedPane {
        let backend = entries == Self.entries ? Self.backend : Handoff.StubBackend(
            capabilities: [.read, .write, .rename], listings: [Self.folder: entries]
        )
        let hosted = try await grids.settled(
            windowedPane(showing: entries, at: Self.folder, backend: backend)
        )
        hosted.pane.focusTable()
        return hosted
    }

    private func briefPane(_ entries: [FileEntry] = entries) async throws -> WindowedPane {
        let hosted = try await listPane(entries)
        try run("view.briefView", in: hosted.pane)
        return hosted
    }

    private func run(_ command: String, in pane: PanelViewController) throws {
        try grids.run(command, in: pane)
        pane.view.layoutSubtreeIfNeeded()
    }

    /// The shape `pane` is drawn in: its view, what that is measured by, and the way it scrolls.
    private func shape(_ pane: PanelViewController) -> PanelViewMode {
        let isGrid = pane.scrollView.documentView === pane.gridView
        #expect((pane.surface === pane.gridView) == isGrid)
        let isBrief = isGrid && pane.gridView.brief != nil
        #expect(pane.scrollView.hasHorizontalScroller == isBrief)
        #expect(pane.scrollView.hasVerticalScroller == !isBrief)
        if isGrid { return isBrief ? .brief : .grid }
        return pane.panel.isTree ? .tree : .list
    }

    private func ticked(in pane: PanelViewController) -> [PanelViewMode] {
        let commands: [(PanelViewMode, String)] = [
            (.tree, "view.treeView"), (.grid, "view.gridView"), (.brief, "view.briefView")
        ]
        return commands.compactMap { mode, command in
            let item = NSMenuItem(
                title: "", action: CommandBinding.selector(for: command), keyEquivalent: ""
            )
            #expect(pane.validateMenuItem(item))
            return item.state == .on ? mode : nil
        }
    }

    private func isOnScreen(_ row: Int, in pane: PanelViewController) -> Bool {
        pane.surface.rect(ofRow: row).minX >= pane.scrollView.contentView.bounds.minX
            && pane.surface.rect(ofRow: row).maxX <= pane.scrollView.contentView.bounds.maxX
    }

    // MARK: - Turning it on and off

    @Test("the command turns the list into columns and back, with the cursor and the keyboard")
    func onAndOff() async throws {
        let hosted = try await listPane()
        let pane = hosted.pane
        pane.surface.placeCursor(onRow: 150)
        for brief in [true, false, true] {
            try run("view.briefView", in: pane)
            #expect(shape(pane) == (brief ? .brief : .list))
            #expect(ticked(in: pane) == (brief ? [.brief] : []))
            #expect(pane.surface.rowCount == 203)
            #expect(pane.surface.cursorRow == 150)
            #expect(pane.surface.visibleRows.contains(150))
            #expect(hosted.window.firstResponder === pane.surface)
        }
        #expect(isOnScreen(150, in: pane))
    }

    @Test("a list, a tree, a grid and Brief view turn each other off, from any to any")
    func eachOther() async throws {
        let hosted = try await listPane()
        let pane = hosted.pane
        pane.surface.placeCursor(onRow: 150)
        let commands: [PanelViewMode: String] = [
            .tree: "view.treeView", .grid: "view.gridView", .brief: "view.briefView"
        ]
        for mode in [.brief, .grid, .brief, .tree, .brief, .grid, .tree] as [PanelViewMode] {
            try run(try #require(commands[mode]), in: pane)
            #expect(shape(pane) == mode)
            #expect(ticked(in: pane) == [mode])
            #expect(pane.surface.cursorRow == 150)
            #expect(pane.surface.visibleRows.contains(150))
            #expect(hosted.window.firstResponder === pane.surface)
            guard mode != .tree else { continue }
            let tile = try #require(pane.gridView.tile(atRow: 150))
            #expect(tile.frame == pane.gridView.rect(ofRow: 150))
            #expect(tile.content.name == pane.panel.currentEntry?.name)
            #expect((tile.briefDensity == nil) == (mode == .grid))
        }
    }

    /// Bars that take room lay out the view that is there when they are changed, and a collection view then
    /// puts back its own.
    @Test("with bars that are always there, a long folder has the one for its shape")
    func barsThatTakeRoom() async throws {
        let pane = try await listPane().pane
        pane.scrollView.scrollerStyle = .legacy
        for command in ["briefView", "briefView", "gridView", "briefView", "treeView", "briefView"] {
            try run("view.\(command)", in: pane)
            // `shape` says which bar there is, and here it is on screen as well.
            let isBrief = shape(pane) == .brief
            #expect(pane.scrollView.horizontalScroller?.isHidden == (isBrief ? false : true)
                || (!isBrief && pane.scrollView.horizontalScroller == nil))
            #expect(pane.scrollView.verticalScroller?.isHidden == (isBrief ? true : false)
                || (isBrief && pane.scrollView.verticalScroller == nil))
        }
    }

    @Test("the menu bar has the command after Grid View")
    func inTheMenu() throws {
        let items = MainMenuBuilder.build().items.compactMap(\.submenu).flatMap(\.items)
        let grid = try #require(items.firstIndex {
            $0.action == #selector(PanelViewController.toggleGridView(_:))
        })
        #expect(items[grid + 1].action == #selector(PanelViewController.toggleBriefView(_:)))
        #expect(items[grid + 1].keyEquivalent.isEmpty)
    }

    @Test("Brief view has no size bars and no size of tile to change")
    func whatItHasNot() async throws {
        let pane = try await briefPane().pane
        pane.isSizeVisualizationEnabled = true
        #expect(!pane.canShowSizeBars)
        #expect(!pane.areSizeBarsVisible)
        #expect(pane.tileZoom == nil)
        try run("view.gridView", in: pane)
        #expect(pane.tileZoom != nil)
        #expect(!pane.canShowSizeBars)
    }

    // MARK: - How wide the columns are

    private func columnWidth(_ pane: PanelViewController) -> CGFloat {
        pane.gridView.geometry.tile.width
    }

    @Test("the columns fit the longest name in the folder, and rows are as tall as the list's")
    func measured() async throws {
        let pane = try await briefPane().pane
        let density = AppPreferences.shared.rowDensity
        #expect(pane.gridView.brief == BriefMetrics(
            density: density, longestName: FileNameRuler.marked.longest(in: [Self.longest])
        ))
        #expect(pane.gridView.geometry.tile.height == density.rowHeight)
        #expect(pane.gridView.iconSize == density.iconSize)
        #expect(pane.gridView.tile(atRow: 2)?.content.name == Self.longest)
        // Its folder's own names once in another one.
        let wide = columnWidth(pane)
        pane.surface.placeCursor(onRow: 1)
        try grids.press(36, "\r", in: pane)
        try await settleUntil { pane.panel.path == Self.folder.appending("a folder") }
        #expect(shape(pane) == .brief)
        #expect(columnWidth(pane) == 96)
        try grids.press(51, "\u{7F}", in: pane)
        try await settleUntil { pane.panel.path == Self.folder }
        #expect(columnWidth(pane) == wide)
        #expect(pane.surface.cursorRow == 1)
    }

    @Test("typing to filter leaves the columns as wide as they are, without the longest name too")
    func filtering() async throws {
        let pane = try await briefPane().pane
        let wide = columnWidth(pane)
        pane.surface.placeCursor(onRow: 5)
        for letter in ["1", "2"] { try grids.press(18, letter, in: pane) }
        #expect(pane.surface.rowCount < 203)
        #expect(pane.gridView.visibleRows.allSatisfy {
            pane.gridView.tile(atRow: $0)?.content.name != Self.longest
        })
        #expect(columnWidth(pane) == wide)
        pane.gridView.cancelOperation(nil)
        #expect(pane.surface.rowCount == 203)
        #expect(columnWidth(pane) == wide)
    }

    @Test("a hidden file's name counts only while hidden files are shown")
    func hiddenNames() async throws {
        let entries = [Self.entry(Self.longest, hidden: true), Self.entry("short.txt")]
        let pane = try await briefPane(entries).pane
        for (shows, longest) in [(false, "short.txt"), (true, Self.longest)] {
            pane.panel.setShowHidden(shows)
            pane.reloadEverything()
            #expect(pane.gridView.brief?.longestName == FileNameRuler.marked.longest(in: [longest]))
        }
    }

    // MARK: - Tabs

    @Test("each tab keeps its own shape, and a new one has the shape of the last")
    func tabs() async throws {
        let hosted = try await briefPane()
        let pane = hosted.pane
        pane.addTab()
        _ = try await grids.settled(hosted)
        #expect(shape(pane) == .brief)
        try run("view.gridView", in: pane)
        for index in [0, 1, 0] {
            pane.selectTab(at: index)
            pane.view.layoutSubtreeIfNeeded()
            #expect(shape(pane) == (index == 0 ? .brief : .grid))
            #expect(pane.surface.rowCount == 203)
            #expect(hosted.window.firstResponder === pane.surface)
        }
    }

    /// The same view draws both, over the same folder's rows, so nothing but the shape is new.
    @Test("a tab not listed yet turns the grid of its folder into columns at once, and back")
    func unlistedTab() async throws {
        let pane = try await listPane().pane
        try run("view.gridView", in: pane)
        for mode in [.brief, .grid] as [PanelViewMode] {
            pane.openInNewTab(Self.folder, activate: false)
            let last = pane.tabs.count - 1
            pane.tabs[last].viewMode = mode
            #expect(!pane.tabs[last].hasLoaded)
            pane.selectTab(at: last)
            #expect(shape(pane) == mode)
            try await settleUntil { pane.tabs[last].hasLoaded }
            pane.view.layoutSubtreeIfNeeded()
            #expect(shape(pane) == mode)
            #expect(pane.gridView.tile(atRow: 1)?.content.name == "a folder")
        }
    }

    @Test("a saved tab opens in Brief view, on the file it was left on")
    func restored() async throws {
        // A folder that is there, since a saved tab of one that is gone opens somewhere else.
        let tmp = VFSPath.local("/tmp")
        let files = (1...200).map { Self.entry(String(format: "file %03d.txt", $0), in: tmp) }
        var tab = PersistedTab(path: tmp, sort: .default, columns: nil, viewMode: .brief)
        #expect(tab.viewMode == "brief")
        tab.cursorPath = "file 180.txt"
        let pane = PanelViewController(
            backend: Handoff.StubBackend(listings: [tmp: files]),
            restoration: PersistedPane(tabs: [tab], activeIndex: 0),
            defaultPath: Self.other, restorationKey: nil
        )
        let window = KeyedWindow.make()
        window.contentViewController = pane
        window.setContentSize(NSSize(width: 700, height: 700))
        #expect(shape(pane) == .brief)
        try await settleUntil { pane.tabs[0].hasLoaded }
        pane.view.layoutSubtreeIfNeeded()
        let row = pane.surface.cursorRow
        #expect(pane.gridView.tile(atRow: row)?.content.name == "file 180.txt")
        #expect(isOnScreen(row, in: pane))
    }
}
