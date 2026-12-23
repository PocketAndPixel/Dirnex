import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// What VoiceOver's questions leave in a grid or Brief view. It asks for files that are off screen, and
/// AppKit fetches a tile for each.
@MainActor
@Suite("A grid read by a screen reader", .serialized)
struct GridPaneScreenReaderTests {
    /// Brief view of the folder first, which draws all its rows, so that the grid after it has tiles to spare.
    private func gridWithTilesToSpare() async throws -> WindowedPane {
        let hosted = try await PaneGridTests().gridPane()
        let grid = hosted.pane.gridView
        try show("view.briefView", in: hosted)
        try show("view.gridView", in: hosted)
        #expect(tiles(in: grid).contains { $0.isHidden })
        #expect(leftovers(in: grid).isEmpty)
        return hosted
    }

    private func show(_ command: String, in hosted: WindowedPane) throws {
        try PaneGridTests().run(command, in: hosted.pane)
        hosted.pane.view.layoutSubtreeIfNeeded()
    }

    private func tiles(in grid: GridPaneView) -> [FileTileView] {
        grid.subviews.compactMap { $0 as? FileTileView }
    }

    /// The tiles on screen that belong to no row.
    private func leftovers(in grid: GridPaneView) -> [String] {
        let placed = (0..<grid.rowCount).compactMap { grid.tile(atRow: $0) }
        return tiles(in: grid)
            .filter { tile in !tile.isHidden && !placed.contains { $0 === tile } }
            .map(\.content.name)
    }

    /// What VoiceOver reads to get from a file to the last one in the folder.
    private func lastFile(after row: Int, in grid: GridPaneView) throws -> FileTileItem {
        let item = try #require(grid.item(at: IndexPath(item: row, section: 0)))
        let last = item.accessibilityAttributeValue(.init(rawValue: "AXLastContentSibling"))
        return try #require(last as? FileTileItem)
    }

    @Test("a file read while it is off screen leaves no tile behind")
    func offScreenFile() async throws {
        let hosted = try await gridWithTilesToSpare()
        let grid = hosted.pane.gridView
        let last = try lastFile(after: 1, in: grid)
        #expect(last.tile.content.name == "file 40.txt")
        #expect(grid.tile(atRow: 41) == nil)
        hosted.pane.view.layoutSubtreeIfNeeded()
        #expect(leftovers(in: grid).isEmpty)
        #expect(grid.visibleRows.allSatisfy { grid.tile(atRow: $0)?.superview === grid })

        try show("view.briefView", in: hosted)
        #expect(leftovers(in: grid).isEmpty)
        withExtendedLifetime(last) {}
    }
}
