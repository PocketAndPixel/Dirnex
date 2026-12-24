import AppKit
import Foundation
import Testing

@testable import Dirnex

/// What the table answers when its pane asks it as a `PaneSurface` (PLAN.md §M47 Slice 1).
@MainActor
@Suite("The table as a pane's surface")
struct FileTableSurfaceTests {
    @Test("the Name column is found wherever a tab's layout has moved it")
    func theNameColumnWhereverItIs() throws {
        let list = SurfaceList(columns: [.size, .name])
        let field = try #require(list.table.nameField(atRow: 3, makeIfNecessary: true))
        #expect(field.stringValue == "name 3")
        #expect(list.table.iconView(atRow: 3)?.identifier?.rawValue == "name icon")
    }

    @Test("a table with no Name column, and a row that is not there, have no name")
    func noName() {
        #expect(
            SurfaceList(columns: [.size]).table.nameField(atRow: 3, makeIfNecessary: true) == nil
        )
        let list = SurfaceList(columns: [.name])
        for row in [-1, 100] {
            #expect(list.table.nameField(atRow: row, makeIfNecessary: true) == nil)
            #expect(list.table.iconView(atRow: row) == nil)
            #expect(list.table.rect(ofRow: row).isEmpty)
        }
    }

    @Test("the rows on screen are the ones scrolled to, and a row off screen has no icon view")
    func rowsOnScreen() throws {
        let list = SurfaceList(columns: [.name])
        #expect(list.table.visibleRows.lowerBound == 0)
        #expect((5...20).contains(list.table.visibleRows.count))

        list.table.scrollRowToVisible(60)
        list.table.layoutSubtreeIfNeeded()
        #expect(list.table.visibleRows.contains(60))
        #expect(!list.table.visibleRows.contains(0))
        #expect(list.table.iconView(atRow: 60) != nil)
        #expect(list.table.iconView(atRow: 90) == nil)
    }

    @Test("an empty table has no rows on screen, and a page of one row")
    func emptyTable() {
        let list = SurfaceList(columns: [.name], rows: 0)
        #expect(list.table.visibleRows.isEmpty)
        #expect(list.table.pageStep == 1)
        #expect(list.table.cursorRow == -1)
    }

    @Test("reloading one row leaves the cursor, and asks for that row alone")
    func reloadingOneRow() {
        let list = SurfaceList(columns: [.name])
        list.table.placeCursor(onRow: 2)
        list.asked = []

        list.table.reloadRow(4)
        list.table.layoutSubtreeIfNeeded()
        #expect(list.asked == [4])
        #expect(list.table.cursorRow == 2)

        // A size that lands after its row has gone asks for nothing.
        list.asked = []
        list.table.reloadRow(100)
        list.table.reloadRow(-1)
        list.table.layoutSubtreeIfNeeded()
        #expect(list.asked.isEmpty)
    }

    @Test("the cursor goes where it is placed, and nowhere for no row")
    func placingTheCursor() {
        let list = SurfaceList(columns: [.name])
        list.table.placeCursor(onRow: 7)
        #expect(list.table.cursorRow == 7)
        list.table.placeCursor(onRow: nil)
        #expect(list.table.cursorRow == -1)
    }
}

/// Which files may name a pane's table (PLAN.md §M47 Slice 1).
///
/// A pane that is drawn another way keeps its table, off screen and out of date, so a line written to
/// `tableView` still compiles, still runs, and does nothing anybody sees. Nothing else would catch it.
@Suite("Only the table's own files name it")
struct PaneSurfaceRuleTests {
    /// The files that are about the table: its setup and cells, the drags it starts and takes, its
    /// columns and headers, the size-bar column, the tree's guides, and its row height.
    private static let tablesOwn: Set<String> = [
        "PanelViewController+Table.swift",
        "PanelViewController+TableDragDrop.swift",
        "PanelViewController+Columns.swift",
        "PanelViewController+SizeBarColumn.swift",
        "PanelViewController+TreeGuides.swift",
        "PanelViewController+Density.swift"
    ]

    private static let sources = URL(filePath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().appending(path: "Dirnex")

    /// The lines of `file` that name a table, comments left out.
    private static func lines(of file: URL, naming names: [String]) throws -> [String] {
        try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { line in !line.hasPrefix("//") && names.contains { line.contains($0) } }
    }

    @Test("a pane's other files ask the surface")
    func paneFiles() throws {
        let files = try FileManager.default
            .contentsOfDirectory(
                at: Self.sources.appending(path: "Browser"),
                includingPropertiesForKeys: nil
            )
            .filter { $0.lastPathComponent.hasPrefix("PanelViewController") }
        // A moved folder would leave nothing to read, and nothing to find.
        try #require(files.count > 60)
        try #require(Self.tablesOwn.isSubset(of: files.map(\.lastPathComponent)))

        for file in files where !Self.tablesOwn.contains(file.lastPathComponent) {
            let named = try Self.lines(of: file, naming: ["tableView", "FileTableView"])
            if file.lastPathComponent == "PanelViewController.swift" {
                // Where the table is made, and where it is handed out as the surface.
                #expect(named == [
                    "let tableView = FileTableView()",
                    "var surface: any PaneSurface { isGridInstalled ? gridView : tableView }"
                ])
            } else {
                #expect(named.isEmpty, "\(file.lastPathComponent) names the table")
            }
        }
        // The grid the same way: made and handed out in one place, set up and filled in another.
        for file in files where file.lastPathComponent != "PanelViewController+Grid.swift" {
            let named = try Self.lines(of: file, naming: ["gridView", "GridPaneView"])
                .filter { !$0.contains("toggleGridView") }
            #expect(named == (file.lastPathComponent == "PanelViewController.swift" ? [
                "private(set) lazy var gridView = makeGridView()",
                "var surface: any PaneSurface { isGridInstalled ? gridView : tableView }"
            ] : []), "\(file.lastPathComponent) names the grid")
        }
    }

    @Test("the rest of the app reaches a pane's rows through its surface")
    func everyOtherFile() throws {
        let walk = try #require(FileManager.default.enumerator(
            at: Self.sources, includingPropertiesForKeys: nil
        ))
        let files = walk.compactMap { $0 as? URL }.filter {
            $0.pathExtension == "swift" && !$0.lastPathComponent.hasPrefix("PanelViewController")
                && !$0.lastPathComponent.hasPrefix("FileTableView")
        }
        try #require(files.count > 200)
        var paneExtensions = 0
        for file in files {
            // `panel.tableView` and friends; other windows have tables of their own by that name.
            var names = [
                "FileTableView", "panel.tableView", "pane.tableView", "Panel.tableView",
                "Pane.tableView"
            ]
            // Inside an extension of the pane the bare name is the pane's own, whatever the file is
            // called. The slideshow's step was one, and stood still in a grid (2026-12-23).
            if try !Self.lines(of: file, naming: ["extension PanelViewController"]).isEmpty {
                names += ["tableView", "gridView"]
                paneExtensions += 1
            }
            let named = try Self.lines(of: file, naming: names)
            #expect(named.isEmpty, "\(file.lastPathComponent) names a pane's table")
        }
        #expect(paneExtensions > 0)
    }
}

/// A table of 100 rows in the given columns, ten or so on screen, noting which rows it is asked for.
@MainActor
private final class SurfaceList: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    let table = FileTableView()
    var asked: Set<Int> = []
    private let rows: Int
    private let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 240))

    init(columns: [PanelViewController.Column], rows: Int = 100) {
        self.rows = rows
        super.init()
        for column in columns {
            table.addTableColumn(NSTableColumn(
                identifier: NSUserInterfaceItemIdentifier(column.rawValue)
            ))
        }
        table.rowHeight = 22
        table.dataSource = self
        table.delegate = self
        scrollView.documentView = table
        table.reloadData()
        scrollView.layoutSubtreeIfNeeded()
        table.layoutSubtreeIfNeeded()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        asked.insert(row)
        let name = tableColumn?.identifier.rawValue ?? ""
        let cell = NSTableCellView()
        let field = NSTextField(labelWithString: "\(name) \(row)")
        let icon = NSImageView()
        icon.identifier = NSUserInterfaceItemIdentifier("\(name) icon")
        cell.addSubview(field)
        cell.addSubview(icon)
        cell.textField = field
        cell.imageView = icon
        return cell
    }
}
