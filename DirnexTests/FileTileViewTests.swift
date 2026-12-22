import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// What one tile of the grid says of its file, and what it draws while the picture is not in (PLAN.md
/// §M47 Slice 4).
@MainActor
@Suite("A tile in the grid")
struct FileTileViewTests {
    @Test("a tile that was a marked, tagged, hidden file's says none of it as `..`")
    func reusedForTheParentRow() {
        // The host is held by name: the pane holds it weakly.
        let hosted = windowedPane()
        let pane = hosted.pane
        let tile = FileTileView(frame: NSRect(origin: .zero, size: GridMetrics.tile))
        tile.content = FileTileContent(
            name: "x", isMarked: true, isDimmed: true, typeColor: .systemGreen,
            tags: [FinderTag(name: "Red", color: .red)], syncStatus: .downloading,
            gitStatus: .modified
        )
        #expect(tile.pictureView.alphaValue == 0.5)
        #expect(tile.tagDots.intrinsicContentSize.width > 0)
        pane.fill(tile, forRow: 0)
        tile.layoutSubtreeIfNeeded()
        #expect(tile.content == FileTileContent(name: ".."))
        #expect(tile.pictureView.alphaValue == 1)
        #expect(tile.pictureView.image != nil)
        #expect(tile.nameLabel.textColor == .labelColor)
        for badge in [tile.tagDots, tile.syncBadge, tile.gitBadge] as [NSView] {
            #expect(badge.frame.width == 0)
        }
        #expect(tile.nameLabel.frame.width == GridMetrics.pictureSide)
    }

    @Test("a name's ink is the cursor's, then the mark's, then its type's, as in the list")
    func ink() {
        let tile = FileTileView(frame: NSRect(origin: .zero, size: GridMetrics.tile))
        tile.palette = PanelPalette(cursor: .yellow, mark: .purple)
        tile.content = FileTileContent(name: "x", typeColor: .systemGreen)
        #expect(tile.nameLabel.textColor == .systemGreen)
        tile.content.isMarked = true
        #expect(tile.nameLabel.textColor == .purple)
        #expect(tile.nameLabel.font == .boldSystemFont(ofSize: NSFont.systemFontSize))
        tile.cursor = .unfocused
        #expect(tile.nameLabel.textColor == .purple)
        tile.cursor = .focused
        #expect(tile.nameLabel.textColor == .black)
        // What a hover floats is off the cursor's fill, so it keeps the file's own.
        #expect((tile.nameLabel.cell as? ExpandingLabelCell)?.expansionInk == .purple)
    }

    @Test(
        "an icon standing in for a picture is as wide as the tile's square, and a row's is as it was"
    )
    func placeholders() {
        for icon in [RowIcon.folder, .type(.pdf), .item(packageType: nil)] {
            let row = FileIconProvider.placeholder(for: icon)
            #expect(FileIconProvider.placeholder(for: icon, side: 16) === row)
            let tile = FileIconProvider.placeholder(for: icon, side: GridMetrics.pictureSide)
            #expect(
                tile.size == NSSize(width: GridMetrics.pictureSide, height: GridMetrics.pictureSide)
            )
            #expect(FileIconProvider.placeholder(for: icon, side: GridMetrics.pictureSide) === tile)
            #expect(row.size.width == 32)
        }
    }
}
