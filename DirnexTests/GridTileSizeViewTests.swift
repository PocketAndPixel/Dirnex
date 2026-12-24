import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// What a grid does when its tiles change size (PLAN.md §M47 Slice 6). The sizes themselves are
/// `GridTileSizeTests`, and what the keys do with them `TileZoomTests`.
@MainActor
@Suite("Another size of tile")
struct GridTileSizeViewTests {
    @Test("a tile is its picture and a name under it, and a small one is wide enough for a name")
    func measures() {
        #expect(GridMetrics.tile(.medium) == CGSize(width: 144, height: 180))
        #expect(GridMetrics.tile(.extraLarge) == CGSize(width: 272, height: 308))
        #expect(GridMetrics.tile(.extraSmall) == CGSize(width: 120, height: 116))
        for size in GridTileSize.allCases {
            let height = GridMetrics.tile(size).height
            #expect(GridMetrics.pictureSide(inTileOfHeight: height) == size.side)
        }
        // A camera's name, on one line, in the field as the tile draws it.
        let tile = FileTileView(frame: NSRect(origin: .zero, size: GridMetrics.tile(.extraSmall)))
        for name in ["DSC_1234.NEF", "IMG_1234.HEIC"] {
            tile.content = FileTileContent(name: name)
            tile.layoutSubtreeIfNeeded()
            let cell = tile.nameLabel.cell
            let needed = cell?.cellSize(forBounds: NSRect(
                x: 0, y: 0, width: tile.nameLabel.frame.width, height: 1000
            ))
            #expect(needed?.height ?? 0 <= GridMetrics.nameHeight / 2 + 1, "\(name)")
        }
    }

    @Test("every tile on screen takes the new size, picture and name, and is asked for once")
    func tilesTakeTheSize() throws {
        for size in GridTileSize.allCases where size != .standard {
            let fixture = GridFixture(cursor: 1)
            fixture.grid.tileSize = size
            fixture.layOut()
            #expect(fixture.grid.iconSize == size.side)
            let rows = fixture.grid.visibleRows
            #expect(!rows.isEmpty)
            for row in rows {
                let tile = try #require(fixture.grid.tile(atRow: row))
                #expect(tile.frame == fixture.grid.rect(ofRow: row))
                #expect(tile.frame.size == GridMetrics.tile(size))
                tile.layoutSubtreeIfNeeded()
                #expect(tile.pictureView.frame.size == NSSize(width: size.side, height: size.side))
                #expect(tile.bounds.contains(tile.pictureView.frame))
                #expect(
                    tile.nameLabel.frame.minY == tile.pictureView.frame.maxY + GridMetrics.nameGap
                )
                #expect(tile.nameLabel.frame.maxY == tile.bounds.maxY - GridMetrics.padding)
            }
            #expect(Set(rows).isSubset(of: fixture.filled), "\(size)")
        }
    }

    /// Where the pane was scrolled to is other rows among tiles of another size, so the rows to fill are
    /// known only once the pane has moved to keep the cursor's line.
    @Test("so does every tile on screen deep in a folder, those that were there before too")
    func tilesTakeTheSizeDeepInAFolder() {
        let fixture = GridFixture(rows: 3000, cursor: 1500)
        for size in [GridTileSize.small, .extraLarge, .extraSmall, .medium] {
            let before = Set(fixture.grid.visibleRows)
            fixture.filled = []
            fixture.grid.tileSize = size
            fixture.layOut()
            let rows = Set(fixture.grid.visibleRows)
            #expect(!rows.isDisjoint(with: before), "\(size)")
            #expect(rows.isSubset(of: fixture.filled), "\(size)")
        }
    }

    /// A tile kept for a scroll back would come on screen with a picture of the old size.
    @Test("no tile has a view but those on screen, so none is missed")
    func noTilesInReserve() {
        let fixture = GridFixture(rows: 3000, cursor: 1500)
        for size in [GridTileSize.extraSmall, .extraLarge, .medium] {
            fixture.grid.tileSize = size
            fixture.layOut()
            fixture.grid.scrollRowToVisible(700)
            fixture.layOut()
            let withViews = (0..<3000).filter { fixture.grid.tile(atRow: $0) != nil }
            #expect(withViews == Array(fixture.grid.visibleRows), "\(size)")
        }
    }

    @Test("the cursor keeps its place on screen through every size and back, and reports no move")
    func cursorStays() {
        let fixture = GridFixture(rows: 3000, cursor: 1500)
        let before = fixture.offsetOnScreen(ofRow: 1500)
        #expect(before > 0)
        for size in [GridTileSize.small, .extraSmall, .small, .medium] {
            fixture.grid.tileSize = size
            fixture.layOut()
            #expect(fixture.offsetOnScreen(ofRow: 1500) == before, "\(size)")
        }
        #expect(fixture.grid.cursorRow == 1500)
        #expect(fixture.recorder.calls.isEmpty)
    }

    @Test("a cursor at the bottom of the pane is still wholly on screen in larger tiles")
    func cursorStaysOnScreen() {
        let fixture = GridFixture(rows: 3000, cursor: 1500)
        for size in [GridTileSize.large, .extraLarge] {
            fixture.grid.tileSize = size
            fixture.layOut()
            #expect(fixture.grid.visibleRect.contains(fixture.grid.rect(ofRow: 1500)), "\(size)")
        }
    }

    @Test("a name open for typing goes on, over its own tile")
    func renameGoesOn() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        fixture.renaming = 4
        fixture.grid.reloadRow(4)
        let field = try #require(fixture.grid.nameEditing?.field)
        #expect(fixture.window.makeFirstResponder(field))
        field.currentEditor()?.string = "half a na"

        fixture.grid.tileSize = .small
        fixture.layOut()
        #expect(fixture.grid.nameEditing?.field === field)
        #expect(field.currentEditor()?.string == "half a na")
        #expect(fixture.typed.isEmpty)
        let tile = try #require(fixture.grid.tile(atRow: 4))
        tile.layoutSubtreeIfNeeded()
        #expect(field.frame.minX == tile.frame.minX + 1)
        #expect(field.frame.width == tile.frame.width - 2)
        #expect(
            field.frame.minY
                == tile.frame.minY + tile.nameLabel.frame.minY - GridNameField.inset
        )
    }

    @Test("a rectangle being drawn ends, since it began among other tiles")
    func rectangleEnds() throws {
        let fixture = GridFixture(focused: true)
        fixture.grid.beginRectangle(from: try fixture.mouse(.leftMouseDragged, onRow: nil))
        #expect(fixture.grid.rectangle != nil)
        fixture.grid.tileSize = .small
        #expect(fixture.grid.rectangle == nil)
    }

    /// The pane may hold another folder by then, whose rows are not the ones this view last had.
    @Test("a grid that is not on screen asks for nothing until it is")
    func offScreen() {
        let fixture = GridFixture(rows: 100)
        fixture.scrollView.removeFromSuperview()
        fixture.filled = []
        fixture.grid.tileSize = .extraLarge
        #expect(fixture.filled.isEmpty)
        fixture.window.contentView?.addSubview(fixture.scrollView)
        fixture.grid.reloadRows()
        fixture.layOut()
        #expect(fixture.grid.tile(atRow: 0)?.frame.size == GridMetrics.tile(.extraLarge))
    }
}
