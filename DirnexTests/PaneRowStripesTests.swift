import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// The rounded corners of the list's and the tree's rows (2026-12-23): the cursor's fill, the folder a
/// drop would go into, and the gray of every other row, on the rows and in the space under them.
///
/// What every striped table shares is `StripedTableViewTests`. Drawn at 2x whatever the display, so that a corner is the same pixels on a Mac and on the CI runner.
@MainActor
@Suite("Rounded rows in a pane", .serialized)
struct PaneRowStripesTests {
    private static let scale: CGFloat = 2
    private static let appearances = [NSAppearance.Name.aqua, .darkAqua]

    // MARK: - One row

    enum Fill: CaseIterable {
        case stripe, unfocusedCursor, focusedCursor, customCursor, dropTarget

        @MainActor
        func style(_ row: PanelRowView) {
            row.isStriped = self == .stripe
            row.isSelected = [.unfocusedCursor, .focusedCursor, .customCursor].contains(self)
            row.isEmphasized = self == .focusedCursor || self == .customCursor
            row.cursorColor = self == .customCursor ? .systemTeal : nil
            row.isTargetForDropOperation = self == .dropTarget
        }
    }

    /// The corner is compared with Brief view's own cursor, drawn by its tile, rather than with a number.
    /// The row is a pane's, since AppKit draws another cursor in a row that is in no table.
    @Test("every fill of a row has the corners of Brief view's cursor", arguments: Fill.allCases)
    func cornersAreBriefs(_ fill: Fill) async throws {
        let hosted = try await Self.pane()
        let row = try Self.emptyRow(of: hosted.pane)
        fill.style(row)

        for name in Self.appearances {
            row.appearance = NSAppearance(named: name)
            // Or what is behind the corners would not be drawn. In light, AppKit's own stripe is.
            #expect(!row.isOpaque)
            let tile = FileTileView(frame: row.bounds)
            tile.briefDensity = .regular
            tile.cursor = .focused
            tile.appearance = row.appearance

            let expected = try BitmapPixels(capturing: tile, scale: Self.scale)
            let drawn = try BitmapPixels(capturing: row, scale: Self.scale)
            #expect(expected.rgba(x: 0, y: 0).w < 0.1)
            // The stripe is translucent in dark, so each corner is measured against the row's middle.
            let full = drawn.rgba(x: drawn.width / 2, y: drawn.height / 2).w
            try #require(full > 0, "\(name.rawValue)")
            let side = Int(RowStripes.cornerRadius * Self.scale)
            let wrong = Self.corners(of: drawn, side: side).filter { x, y in
                abs(drawn.rgba(x: x, y: y).w / full - expected.rgba(x: x, y: y).w) >= 0.1
            }
            #expect(wrong.isEmpty, "\(name.rawValue): \(wrong.count) pixels")
        }
    }

    @Test("a row between two stripes draws nothing of its own")
    func plainRow() async throws {
        let hosted = try await Self.pane()
        let row = try Self.emptyRow(of: hosted.pane)
        row.isStriped = false
        let drawn = try BitmapPixels(capturing: row, scale: Self.scale)
        let inked = (0..<drawn.height).filter { drawn.rgba(x: drawn.width / 2, y: $0) != .zero }
        #expect(inked.isEmpty)
    }

    /// A row of the pane's own, away from the cursor, with nothing in it but what it draws itself.
    private static func emptyRow(of pane: PanelViewController) throws -> PanelRowView {
        let row = try #require(
            pane.tableView.rowView(atRow: 3, makeIfNecessary: true) as? PanelRowView
        )
        for cell in row.subviews { cell.isHidden = true }
        return row
    }

    private static func corners(of bitmap: BitmapPixels, side: Int) -> [(Int, Int)] {
        let left = 0..<side, right = (bitmap.width - side)..<bitmap.width
        let top = 0..<side, bottom = (bitmap.height - side)..<bitmap.height
        return [left, right].flatMap { columns in
            [top, bottom].flatMap { rows in
                columns.flatMap { x in rows.map { (x, $0) } }
            }
        }
    }

    // MARK: - A pane

    private static let six = VFSPath.local("/tmp/dirnex-stripes-six")
    private static let three = VFSPath.local("/tmp/dirnex-stripes-three")
    private static let hundred = VFSPath.local("/tmp/dirnex-stripes-hundred")

    private static func files(_ count: Int, in folder: VFSPath) -> [FileEntry] {
        (1...count).map {
            PaneGridTests.entry(String(format: "file %03d.txt", $0), in: folder)
        }
    }

    private static func pane() async throws -> WindowedPane {
        let hosted = windowedPane(
            showing: files(6, in: six), at: six,
            backend: Handoff.StubBackend(capabilities: [.read], listings: [
                six: files(6, in: six), three: files(3, in: three), hundred: files(100, in: hundred)
            ])
        )
        hosted.window.setContentSize(NSSize(width: 480, height: 500))
        try await settleUntil { hosted.pane.tabs[hosted.pane.activeTabIndex].hasLoaded }
        hosted.pane.view.layoutSubtreeIfNeeded()
        return hosted
    }

    /// The list, and the tree, which is the same table. With `..`, six files are seven rows, and three are
    /// four, so going between them changes which rows the stripes below stand for. A hundred leave no room
    /// under them, and coming back has to bring the stripes back.
    @Test(
        "the stripes run on under the last row, whatever the folder holds",
        arguments: [false, true]
    )
    func stripesRunOn(tree: Bool) async throws {
        let hosted = try await Self.pane()
        let pane = hosted.pane
        let table = pane.tableView
        if tree { try PaneGridTests().run("view.treeView", in: pane) }
        #expect(pane.panel.isTree == tree)

        for (folder, rows) in [(Self.six, 7), (Self.three, 4), (Self.hundred, 101), (Self.six, 7)] {
            pane.navigate(to: folder)
            try await settleUntil { pane.panel.path == folder && table.numberOfRows == rows }
            pane.view.layoutSubtreeIfNeeded()
            try expectRowStripes(in: table, rows: rows)
        }

        // Shorter, as the terminal drawer makes it, and back.
        for height in [360.0, 500] {
            hosted.window.setContentSize(NSSize(width: 480, height: height))
            pane.view.layoutSubtreeIfNeeded()
            try expectRowStripes(in: table, rows: 7)
        }
    }
}
