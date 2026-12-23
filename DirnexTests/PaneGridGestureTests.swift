import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// What F2, a drag, a drop, a rectangle and a Force Click on a tile come to in the pane (PLAN.md §M47
/// Slice 5). The grid's half of each is `GridRenameTests`, `GridDragTests` and `GridDropTests`.
extension PaneGridTests {
    // MARK: - F2

    /// A grid over a real folder of `names`, which `body` may rename in. The pane leaves its window
    /// before the folder goes (`RetainedWindows`).
    private func withFiles(
        _ names: [String], _ body: (WindowedPane, URL) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(
            path: "grid-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in names { try Data(name.utf8).write(to: directory.appending(path: name)) }
        let folder = VFSPath.local(directory.path)
        let hosted = try await settled(windowedPane(
            showing: LocalBackend().listDirectory(at: folder), at: folder, backend: LocalBackend()
        ))
        defer { hosted.window.contentViewController = nil }
        hosted.pane.focusTable()
        hosted.pane.toggleGridView(nil)
        hosted.pane.view.layoutSubtreeIfNeeded()
        try await body(hosted, directory)
    }

    private func place(_ row: Int, in pane: PanelViewController) {
        pane.surface.placeCursor(onRow: row)
        pane.reconcileCursorFromTable()
    }

    @Test("F2 opens the name on the tile without its ending selected, and Return renames the file")
    func renames() async throws {
        try await withFiles(["before.txt", "other.txt"]) { hosted, directory in
            let pane = hosted.pane
            place(1, in: pane)
            try run("file.rename", in: pane)
            #expect(pane.renamingEntryID?.lastComponent == "before.txt")
            #expect(pane.deferRefreshIfRenaming())
            // Nothing of the name is left under the field.
            #expect(pane.gridView.tile(atRow: 1)?.content.name.isEmpty == true)
            let editor = try #require(hosted.window.firstResponder as? NSTextView)
            #expect(editor.string == "before.txt")
            #expect(editor.selectedRange() == NSRange(location: 0, length: 6))

            editor.insertText("zebra", replacementRange: editor.selectedRange())
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            let renamed = directory.appending(path: "zebra.txt").path
            try await settleUntil { FileManager.default.fileExists(atPath: renamed) }
            try await settleUntil { pane.panel.currentEntry?.name == "zebra.txt" }
            pane.view.layoutSubtreeIfNeeded()
            #expect(pane.gridView.tile(atRow: 1)?.content.name == "other.txt")
            #expect(pane.gridView.tile(atRow: 2)?.content.name == "zebra.txt")
            #expect(pane.surface.cursorRow == 2)
            #expect(hosted.window.firstResponder === pane.gridView)
            #expect(!pane.gridView.subviews.contains { $0 is GridNameField })
            #expect(hosted.host.recordedUndo.count == 1)
        }
    }

    @Test("Esc leaves the file as it was, and Return on the same name does too")
    func renamesNothing() async throws {
        try await withFiles(["before.txt"]) { hosted, directory in
            let pane = hosted.pane
            for typed in ["after", nil] {
                place(1, in: pane)
                pane.beginRename()
                let editor = try #require(hosted.window.firstResponder as? NSTextView)
                if let typed {
                    editor.insertText(typed, replacementRange: editor.selectedRange())
                    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
                } else {
                    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                }
                #expect(pane.renamingEntryID == nil)
                #expect(hosted.window.firstResponder === pane.gridView)
                #expect(pane.gridView.tile(atRow: 1)?.content.name == "before.txt")
                #expect(!pane.gridView.subviews.contains { $0 is GridNameField })
            }
            let left = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            #expect(left == ["before.txt"])
        }
    }

    @Test("F2 with the cursor scrolled away comes back to it, and a ⌘-click ends the edit")
    func renameOffScreen() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        place(3, in: pane)
        pane.gridView.scrollRowToVisible(41)
        pane.view.layoutSubtreeIfNeeded()
        try #require(!pane.gridView.visibleRows.contains(3))
        pane.beginRename()
        #expect(pane.renamingEntryID?.lastComponent == "file 02.txt")
        #expect(pane.gridView.visibleRows.contains(3))

        #expect(pane.paneSurface(pane.gridView, didClickRow: 1, modifiers: .command))
        pane.view.layoutSubtreeIfNeeded()
        #expect(pane.renamingEntryID == nil)
        #expect(pane.gridView.tile(atRow: 3)?.content.name == "file 02.txt")
        #expect(!pane.gridView.subviews.contains { $0 is GridNameField })
    }

    @Test("a Force Click on a tile is F2, and on `..` nothing")
    func forceClick() async throws {
        let pane = try await gridPane().pane
        for (row, name) in [(0, nil), (2, "file 01.txt")] as [(Int, String?)] {
            let press = try mouse(.leftMouseDown, at: center(of: row, in: pane), in: pane)
            pane.gridView.mouseDown(with: press)
            for stage in [1, 2, 1, 0] { pane.gridView.pressureReached(stage: stage) }
            #expect(pane.renamingEntryID == nil)
            pane.gridView.mouseUp(with: press)
            #expect(pane.renamingEntryID?.lastComponent == name)
        }
    }

    // MARK: - The mouse

    private func center(of row: Int, in pane: PanelViewController) -> NSPoint {
        let rect = pane.gridView.rect(ofRow: row)
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    private func mouse(
        _ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags = [],
        in pane: PanelViewController
    ) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(
            with: type, location: pane.gridView.convert(point, to: nil), modifierFlags: flags,
            timestamp: 0, windowNumber: pane.view.window?.windowNumber ?? 0, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1
        ))
    }

    /// Draw a rectangle from the grid's corner to the middle of `row`, and let go of it unless `held`.
    private func rectangle(
        to row: Int, _ flags: NSEvent.ModifierFlags = [], held: Bool = false,
        in pane: PanelViewController
    ) throws {
        let grid = pane.gridView
        grid.mouseDown(with: try mouse(.leftMouseDown, at: NSPoint(x: 1, y: 1), flags, in: pane))
        let end = center(of: row, in: pane)
        grid.mouseDragged(with: try mouse(.leftMouseDragged, at: end, flags, in: pane))
        if !held { grid.mouseUp(with: try mouse(.leftMouseUp, at: end, flags, in: pane)) }
    }

    private func marked(in pane: PanelViewController) -> [String] {
        pane.panel.selectedEntries.map(\.name)
    }

    @Test("a rectangle marks what it covers on top of the marks there were, as one step to undo")
    func rectangleMarks() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        place(9, in: pane)
        pane.panel.setSelection([Self.folder.appending("file 30.txt")])
        try rectangle(to: 2, in: pane)
        #expect(marked(in: pane) == ["a folder", "file 01.txt", "file 30.txt"])
        // `..` is under it too, and the cursor is where it was.
        #expect(pane.surface.cursorRow == 9)
        #expect(pane.panel.cursor == 8)
        let looks = (0..<4).map { pane.gridView.tile(atRow: $0)?.content.isMarked }
        #expect(looks == [false, true, true, false])
        #expect(hosted.host.selectionJournal.records.count == 1)

        // A click afterwards marks nothing and takes nothing back.
        try rectangle(to: 2, in: pane)
        #expect(hosted.host.selectionJournal.records.count == 1)
    }

    @Test("with ⌘ held it flips them, and shrinking it lets go of what it no longer covers")
    func rectangleFlips() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        pane.panel.setSelection([Self.folder.appending("a folder")])
        try rectangle(to: 3, .command, held: true, in: pane)
        #expect(marked(in: pane) == ["file 01.txt", "file 02.txt"])
        let nearer = center(of: 2, in: pane)
        pane.gridView.mouseDragged(
            with: try mouse(.leftMouseDragged, at: nearer, .command, in: pane)
        )
        #expect(marked(in: pane) == ["file 01.txt"])
        #expect(pane.gridView.tile(atRow: 3)?.content.isMarked == false)
        #expect(hosted.host.selectionJournal.records.isEmpty)
        pane.gridView.mouseUp(with: try mouse(.leftMouseUp, at: nearer, .command, in: pane))
        #expect(hosted.host.selectionJournal.records.count == 1)
    }

    @Test("Esc puts the marks back, and leaves nothing to undo")
    func rectangleGivenUp() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        pane.panel.setSelection([Self.folder.appending("file 03.txt")])
        try rectangle(to: 2, held: true, in: pane)
        #expect(marked(in: pane).count == 3)
        pane.gridView.cancelOperation(nil)
        #expect(marked(in: pane) == ["file 03.txt"])
        #expect(pane.gridView.tile(atRow: 2)?.content.isMarked == false)
        #expect(hosted.host.selectionJournal.records.isEmpty)
        #expect(pane.rectangleMarks == nil)
    }

    @Test("a marked file that goes while a rectangle is drawn is not marked again")
    func rectangleOverAChange() async throws {
        try await withFiles(["one.txt", "two.txt", "zoo.txt"]) { hosted, directory in
            let pane = hosted.pane
            pane.panel.setSelection(Set(pane.panel.displayedEntries.suffix(1).map(\.id)))
            #expect(marked(in: pane) == ["zoo.txt"])
            try rectangle(to: 1, held: true, in: pane)
            try FileManager.default.removeItem(at: directory.appending(path: "zoo.txt"))
            pane.refreshCurrentDirectory()
            try await settleUntil { pane.panel.count == 2 }
            pane.view.layoutSubtreeIfNeeded()
            let end = center(of: 2, in: pane)
            pane.gridView.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: pane))
            pane.gridView.mouseUp(with: try mouse(.leftMouseUp, at: end, in: pane))
            #expect(pane.panel.selection.map(\.lastComponent).sorted() == ["one.txt", "two.txt"])
        }
    }

    @Test("a pane taken to another folder under the rectangle marks nothing there")
    func rectangleLeftBehind() async throws {
        let hosted = try await gridPane()
        let pane = hosted.pane
        try rectangle(to: 2, held: true, in: pane)
        pane.navigate(to: Self.other)
        try await settleUntil { pane.panel.path == Self.other && pane.surface.rowCount == 2 }
        let count = hosted.host.selectionJournal.records.count
        pane.gridView.mouseUp(with: try mouse(.leftMouseUp, at: .zero, in: pane))
        #expect(pane.panel.selection.isEmpty)
        #expect(hosted.host.selectionJournal.records.count == count)
        #expect(pane.rectangleMarks == nil)
    }

    // MARK: - Dragging and dropping

    /// The names a drag that starts on `row` would carry.
    private func dragged(from row: Int, in pane: PanelViewController) throws -> [String] {
        var names: [String] = []
        pane.gridView.startDrag = { items, _ in
            let board = NSPasteboard(name: .init("app.dirnex.tests.griddrag"))
            board.clearContents()
            board.writeObjects(items.compactMap { $0.item as? any NSPasteboardWriting })
            let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
            names = urls.map(\.lastPathComponent)
            return nil
        }
        let start = center(of: row, in: pane)
        pane.gridView.mouseDown(with: try mouse(.leftMouseDown, at: start, in: pane))
        let end = NSPoint(x: start.x + 9, y: start.y)
        pane.gridView.mouseDragged(with: try mouse(.leftMouseDragged, at: end, in: pane))
        pane.gridView.mouseUp(with: try mouse(.leftMouseUp, at: end, in: pane))
        return names
    }

    @Test("a tile drags its file, a marked one every marked file, and `..` nothing")
    func dragsFiles() async throws {
        let pane = try await gridPane().pane
        pane.panel.setSelection(Set(["file 01.txt", "file 03.txt"].map(Self.folder.appending)))
        #expect(try dragged(from: 3, in: pane) == ["file 02.txt"])
        #expect(try dragged(from: 4, in: pane) == ["file 01.txt", "file 03.txt"])
        #expect(try dragged(from: 0, in: pane).isEmpty)
    }

    @Test("a drop on a folder's tile goes into it, and anywhere else into the pane's folder")
    func drops() async throws {
        let pane = try await gridPane().pane
        let board = NSPasteboard(name: .init("app.dirnex.tests.griddrop"))
        board.clearContents()
        _ = PanelPasteboard.write([Self.entry("new.txt", in: .local("/tmp/elsewhere"))], to: board)
        let info = StubDraggingInfo(board: board, mask: .copy)
        let inside = Self.folder.appending("a folder")
        for (row, destination) in [(1, inside), (2, Self.folder), (nil, Self.folder)]
            as [(Int?, VFSPath)] {
            let plan = try #require(pane.dropPlan(info, onRow: row))
            #expect(plan.destination == destination)
            #expect(plan.highlightRow == (destination == inside ? 1 : nil))
        }
        // What the list says of a drop on `..`.
        let list = pane.dropPlan(info, row: 0, dropOperation: .on)
        #expect(pane.dropPlan(info, onRow: 0)?.destination == list?.destination)

        info.draggingLocation = pane.gridView.convert(center(of: 1, in: pane), to: nil)
        #expect(pane.gridView.draggingEntered(info) == .copy)
        #expect(pane.gridView.tile(atRow: 1)?.isDropTarget == true)
        // The pane fills its tiles in again as pictures and tags arrive, under a drag too.
        pane.gridView.tile(atRow: 1)?.isDropTarget = false
        pane.gridView.reloadRow(1)
        #expect(pane.gridView.tile(atRow: 1)?.isDropTarget == true)
        pane.gridView.draggingExited(info)
        #expect(pane.gridView.tile(atRow: 1)?.isDropTarget == false)
    }

    // MARK: - Where things open

    @Test("Quick Look zooms from the picture, and a menu for the cursor brings its tile into view")
    func anchors() async throws {
        let pane = try await gridPane().pane
        let grid = pane.gridView
        let tile = grid.rect(ofRow: 2)
        let picture = grid.previewFrame(ofRow: 2)
        #expect(tile.contains(picture))
        #expect(picture.height <= GridMetrics.pictureSide)
        #expect(!picture.isEmpty)

        place(3, in: pane)
        grid.scrollRowToVisible(41)
        pane.view.layoutSubtreeIfNeeded()
        // With no view for it, the tile's own place.
        #expect(grid.previewFrame(ofRow: 3) == grid.rect(ofRow: 3))
        #expect(pane.cursorRowAnchor() == grid.rect(ofRow: 3))
        #expect(grid.visibleRows.contains(3))
    }
}
