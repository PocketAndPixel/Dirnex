import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The rows of the tables in Quick View, Get Info and the dialogs, which draw their selection and their
/// stripes with rounded corners as a pane does (2026-12-24, ``RoundedRowView`` and ``RowStripes``).
///
/// AppKit's own stripes are never used. They are square, and those under the last row had to be repainted
/// by hand whenever the table's height changed (2026-10-14, docs/NOTES.md ▸ Drawing rows and cells).
@Suite("Rounded rows in every table", .serialized)
@MainActor
struct StripedTableViewTests {
    /// Built the way the app builds each one, then searched, so the sheet whose table is a plain one is the
    /// one that fails.
    @Test("every table the app builds makes rounded rows, and none has AppKit's stripes")
    func everyTableIsRounded() throws {
        for (surface, view) in try Self.surfaces() {
            let tables = Self.tables(in: view)
            #expect(!tables.isEmpty, "\(surface) shows no table")
            // The two lists that never had stripes.
            let isStriped = !surface.hasPrefix("Organize")
            for table in tables {
                let row = table.makeView(withIdentifier: NSTableView.rowViewIdentifier, owner: nil)
                #expect(row is RoundedRowView, "\(surface): \(type(of: table))")
                #expect(
                    (table is StripedTableView || table is StripedOutlineView) == isStriped,
                    "\(surface)"
                )
                #expect(!table.usesAlternatingRowBackgroundColors, "\(surface)")
            }
        }
    }

    /// AppKit does this without a layout, and the rows below change places.
    @Test("rows put in and taken out leave the stripes in step", arguments: [false, true])
    func rowsComeAndGo(bordered: Bool) throws {
        let fixture = Fixture(StripedTableView(), bordered: bordered)
        let table = fixture.table, inset: CGFloat = bordered ? 4 : 0
        fixture.show(rows: 5)
        try expectRowStripes(in: table, rows: 5, inset: inset)

        fixture.rows = 6
        table.insertRows(at: [1])
        fixture.settle()
        try expectRowStripes(in: table, rows: 6, inset: inset)

        // As many as before, and every row that stayed is on the other color.
        table.beginUpdates()
        table.removeRows(at: [0])
        table.insertRows(at: [5])
        table.endUpdates()
        fixture.settle()
        try expectRowStripes(in: table, rows: 6, inset: inset)

        for rows in [0, 100, 3] {
            fixture.show(rows: rows)
            try expectRowStripes(in: table, rows: rows, inset: inset)
        }
        // As Quick View's zoom does.
        table.rowHeight = 30
        fixture.settle()
        try expectRowStripes(in: table, rows: 3, inset: inset)
    }

    @Test("opening and closing a branch of a tree leaves the stripes in step")
    func branches() throws {
        let outline = StripedOutlineView()
        let fixture = Fixture(outline, bordered: false)
        fixture.show(rows: 4)
        for (rows, change) in [
            (7, { outline.expandItem(fixture.items[0]) }),
            (10, { outline.expandItem(fixture.items[2]) }),
            (7, { outline.collapseItem(fixture.items[0]) }),
            (4, { outline.collapseItem(fixture.items[2]) })
        ] as [(Int, () -> Void)] {
            change()
            fixture.settle()
            try expectRowStripes(in: outline, rows: rows)
        }
    }

    @Test("selected rows next to each other make one block, rounded at its ends")
    func selectedRowsJoin() throws {
        let fixture = Fixture(StripedTableView(), bordered: false)
        fixture.show(rows: 6)
        for (selected, square) in [
            ([2, 3, 4], [2: "bottom", 3: "top bottom", 4: "top"]), ([2, 4], [2: "", 4: ""])
        ] as [(IndexSet, [Int: String])] {
            fixture.table.selectRowIndexes(selected, byExtendingSelection: false)
            fixture.settle()
            for (row, expected) in square {
                let view = try #require(fixture.table.rowView(atRow: row, makeIfNecessary: false))
                let drawn = try BitmapPixels(capturing: view, scale: 2)
                #expect(drawn.rgba(x: 1, y: drawn.height / 2).w == 1)
                let filled = [("top", 0), ("bottom", drawn.height - 1)].filter { _, y in
                    drawn.rgba(x: 0, y: y).w > 0.9 && drawn.rgba(x: drawn.width - 1, y: y).w > 0.9
                }
                #expect(filled.map(\.0).joined(separator: " ") == expected, "row \(row)")
            }
        }
    }

    @Test("a part of the stripes redrawn alone is the same as when all are")
    func partialRedraw() throws {
        let fixture = Fixture(StripedTableView(), bordered: false)
        fixture.show(rows: 2)
        let view = try #require(fixture.table.subviews.first { $0 is RowStripesView })
        try #require(view.bounds.width >= 100 && view.bounds.height >= 65)
        let whole = try BitmapPixels(capturing: view, scale: 1)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 100, pixelsHigh: 30,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32
        ))
        view.cacheDisplay(in: NSRect(x: 0, y: 35, width: 100, height: 30), to: rep)
        let part = try BitmapPixels(rep)
        let wrong = (0..<30).filter { part.rgba(x: 50, y: $0) != whole.rgba(x: 50, y: $0 + 35) }
        #expect(wrong.isEmpty)
    }

    // MARK: - Fixtures

    /// Every surface with a table, as the app builds it, named for the failure message.
    private static func surfaces() throws -> [(String, NSView)] {
        let entry = FileEntry(
            path: .local("/tmp/a.txt"),
            name: "a.txt",
            kind: .file,
            byteSize: 1,
            modificationDate: Date(timeIntervalSince1970: 0),
            creationDate: Date(timeIntervalSince1970: 0),
            isHidden: false,
            permissions: 0o644,
            inode: 1
        )
        let left = VFSPath.local("/a")
        let right = VFSPath.local("/b")
        let sync = SyncDirectoriesController(
            leftDir: left,
            rightDir: right,
            backend: Handoff.StubBackend(),
            comparisons: SyncComparison.available(between: left.backend, and: right.backend),
            directions: [.leftToRight]
        )
        let checksums = ChecksumReportController(
            report: ChecksumVerificationReport(
                algorithm: .sha256,
                entries: [ChecksumVerificationEntry(name: "a.txt", status: .ok)]
            ),
            manifestName: "a.sha256"
        )
        let rename = MultiRenameController(items: [entry], existingNamesByDirectory: [:])
        let sharing = AccessControlTableController(
            list: AccessControlList(), kind: .file, canEdit: true
        )
        let attributes = ExtendedAttributeTableController(
            attributes: [ExtendedAttribute(name: "com.example.note", data: Data("x".utf8))]
        )
        let tags = MediaTagTableController(
            entries: [MediaTagEntry(name: "ISRC", value: "XX0000000001")]
        )
        let otherTags = try SoundOtherTagsEditor(#require(
            SoundMetadataSave.otherTags(
                fileAt: SoundMetadataEditingTests.fixtures.appending(path: "Sound/lavf-tagged.flac").path
            )
        ))
        return [
            ("Synchronize", sync.view),
            ("Verify Checksums", checksums.view),
            ("Multi-Rename", rename.view),
            ("Get Info ▸ Sharing", sharing.makeView(width: 400)),
            ("Get Info ▸ Attributes", attributes.makeView(width: 400)),
            ("Get Info ▸ Audio, other tags", tags.makeView(width: 400)),
            ("Get Info ▸ Audio, other tags to edit", otherTags.makeView(width: 400)),
            (
                "Get Info ▸ Video",
                MediaTrackTableController(tracks: []).makeView(width: 548, height: 200)
            ),
            ("Organize Scripts", UserScriptsOrganizerController().view),
            ("Organize Workspaces", WorkspaceOrganizerController().view),
            (
                "Quick View table",
                QuickViewTableView(
                    layoutDefaults: ScratchDefaults.fresh("table"), findOptions: .scratch()
                )
            ),
            (
                "Quick View tree",
                QuickViewTreeView(
                    layoutDefaults: ScratchDefaults.fresh("tree"), findOptions: .scratch()
                )
            )
        ]
    }

    private static func tables(in view: NSView) -> [NSTableView] {
        let own = (view as? NSTableView).map { [$0] } ?? []
        return own + view.subviews.flatMap(tables(in:))
    }

    /// A table in a window of its own, showing a number of plain rows. A tree's first and third have three
    /// rows each under them.
    @MainActor
    private final class Fixture: NSObject, NSTableViewDataSource, NSTableViewDelegate,
        NSOutlineViewDataSource, NSOutlineViewDelegate {
        let table: NSTableView
        let items = (0..<4).map { NSNumber(value: $0) }
        var rows = 0
        private let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        init(_ table: NSTableView, bordered: Bool) {
            self.table = table
            super.init()
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
            column.width = 300
            table.addTableColumn(column)
            if !bordered { table.style = .plain }
            table.rowHeight = 20
            table.allowsMultipleSelection = true
            let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
            scrollView.borderType = bordered ? .bezelBorder : .noBorder
            scrollView.documentView = table
            window.contentView = NSView(frame: scrollView.frame)
            window.contentView?.addSubview(scrollView)
            window.isReleasedWhenClosed = false
            RetainedWindows.all.append(window)
            if let outline = table as? NSOutlineView {
                outline.outlineTableColumn = column
                outline.dataSource = self
                outline.delegate = self
            } else {
                table.dataSource = self
                table.delegate = self
            }
        }

        func show(rows: Int) {
            self.rows = rows
            table.reloadData()
            settle()
        }

        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
        }

        func numberOfRows(in tableView: NSTableView) -> Int { rows }

        func tableView(
            _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
        ) -> NSView? { NSView() }

        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            item == nil ? items.count : 3
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            guard let parent = item as? NSNumber else { return items[index] }
            return "\(parent).\(index)" as NSString
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            item as? NSNumber == items[0] || item as? NSNumber == items[2]
        }

        func outlineView(
            _ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any
        ) -> NSView? { NSView() }
    }
}
