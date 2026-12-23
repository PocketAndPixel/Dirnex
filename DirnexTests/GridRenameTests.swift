import AppKit
import Testing

@testable import Dirnex

/// The field a tile's name is typed in (PLAN.md §M47 Slice 5). The rename it ends in is the pane's, and
/// `PaneGridGestureTests`.
@MainActor
@Suite("A name open for typing in the grid")
struct GridRenameTests {
    /// Rename `row` as the pane does: ask for the row again, then for its field, and focus it.
    private func open(_ row: Int, in fixture: GridFixture) throws -> (GridNameField, NSTextView) {
        fixture.renaming = row
        fixture.grid.reloadRow(row)
        fixture.grid.scrollRowToVisible(row)
        let field = try #require(
            fixture.grid.nameField(atRow: row, makeIfNecessary: true) as? GridNameField
        )
        #expect(field.isEditable)
        try #require(fixture.window.makeFirstResponder(field))
        return (field, try #require(field.currentEditor() as? NSTextView))
    }

    private func fields(in fixture: GridFixture) -> Int {
        fixture.grid.subviews.count { $0 is GridNameField }
    }

    @Test("it opens over the name with the name in it, and Return hands on what was typed")
    func commits() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (field, editor) = try open(4, in: fixture)
        let label = try #require(fixture.grid.tile(atRow: 4)?.nameLabel)
        #expect(field.stringValue == "name 4")
        // Over the first line of the name, and no taller than one row needs.
        var line = fixture.grid.convert(label.bounds, from: label)
        line.size.height = GridMetrics.nameHeight / 2
        #expect(field.frame.contains(line))
        #expect(field.frame.height < GridMetrics.nameHeight)
        editor.insertText("after", replacementRange: NSRange(location: 0, length: 6))
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(fixture.typed == ["after"])
        #expect(fields(in: fixture) == 0)
        #expect(fixture.grid.nameField(atRow: 4, makeIfNecessary: false) === label)
    }

    @Test("a click on another tile ends it, once, and puts the cursor there")
    func clickElsewhere() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (_, editor) = try open(4, in: fixture)
        editor.insertText("x", replacementRange: NSRange(location: 6, length: 0))
        fixture.grid.mouseDown(with: try fixture.mouse(.leftMouseDown, onRow: 2))
        #expect(fixture.typed == ["name 4x"])
        #expect(fields(in: fixture) == 0)
        #expect(fixture.grid.cursorRow == 2)
        #expect(fixture.window.firstResponder === fixture.grid)
    }

    /// A field in the tile would end here, and give the file half a name.
    @Test("scrolled out of sight it stays open, with what was typed")
    func scrolling() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (field, editor) = try open(4, in: fixture)
        editor.insertText("half", replacementRange: NSRange(location: 0, length: 6))
        fixture.grid.scrollRowToVisible(90)
        fixture.layOut()
        #expect(fixture.grid.tile(atRow: 4) == nil)
        #expect(fixture.typed.isEmpty)
        #expect(field.currentEditor() === fixture.window.firstResponder)
        fixture.grid.scrollRowToVisible(4)
        fixture.layOut()
        #expect(field.stringValue == "half")
        #expect(fixture.grid.nameField(atRow: 4, makeIfNecessary: false) === field)
    }

    @Test("it opens for a tile off screen too")
    func offScreen() throws {
        let fixture = GridFixture(cursor: 0, focused: true)
        let (field, _) = try open(80, in: fixture)
        fixture.layOut()
        #expect(fixture.grid.visibleRect.contains(field.frame))
    }

    @Test("it grows with a long name, over the tiles below, and no further than the grid")
    func grows() throws {
        let fixture = GridFixture(rows: 6, cursor: 4, focused: true)
        let (field, editor) = try open(4, in: fixture)
        let one = field.frame.height
        // Emptied, it is still a row tall.
        editor.insertText("", replacementRange: NSRange(location: 0, length: 6))
        #expect(field.frame.height == one)
        editor.insertText(
            String(repeating: "word ", count: 6),
            replacementRange: editor.selectedRange()
        )
        let two = field.frame.height
        #expect(two == one + GridMetrics.nameHeight / 2)
        editor.insertText(
            String(repeating: "word ", count: 80),
            replacementRange: editor.selectedRange()
        )
        #expect(field.frame.height > two)
        #expect(field.frame.maxY <= fixture.grid.bounds.maxY)
        #expect(fixture.grid.subviews.last === field)
        // And back to one row with a short name.
        let whole = NSRange(location: 0, length: (editor.string as NSString).length)
        editor.insertText("short", replacementRange: whole)
        #expect(field.frame.height == one)
    }

    @Test("growing past the bottom of the pane it scrolls into view")
    func growsIntoView() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (field, editor) = try open(4, in: fixture)
        editor.insertText(
            String(repeating: "word ", count: 40),
            replacementRange: editor.selectedRange()
        )
        #expect(field.frame.maxY > GridFixture.size.height)
        #expect(field.frame.maxY <= fixture.grid.visibleRect.maxY)
    }

    @Test("another width moves it with its tile")
    func resizing() throws {
        let fixture = GridFixture(cursor: 5, focused: true)
        let (field, _) = try open(5, in: fixture)
        fixture.resize(toWidth: 320)
        #expect(fixture.grid.rect(ofRow: 5).contains(
            NSPoint(x: field.frame.midX, y: field.frame.minY)
        ))
        #expect(fixture.typed.isEmpty)
    }

    @Test("a press in it is the field's, and one beside it the grid's")
    func presses() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (field, _) = try open(4, in: fixture)
        func hit(_ point: NSPoint) -> NSView? {
            fixture.window.contentView?.hitTest(fixture.grid.convert(point, to: nil))
        }
        let inside = try #require(hit(NSPoint(x: field.frame.midX, y: field.frame.midY)))
        #expect(inside.isDescendant(of: field))
        #expect(hit(NSPoint(x: field.frame.midX, y: field.frame.minY - 20)) === fixture.grid)
    }

    @Test("a reload ends it and hands on the name, as the list's does")
    func reloading() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (_, editor) = try open(4, in: fixture)
        editor.insertText("kept", replacementRange: NSRange(location: 0, length: 6))
        fixture.grid.reloadRows()
        #expect(fixture.typed == ["kept"])
        #expect(fields(in: fixture) == 0)
    }

    @Test("taken off screen by another view, it hands on the name and is gone")
    func leavingTheWindow() throws {
        let fixture = GridFixture(cursor: 4, focused: true)
        let (_, editor) = try open(4, in: fixture)
        editor.insertText("kept", replacementRange: NSRange(location: 0, length: 6))
        fixture.scrollView.documentView = NSView()
        #expect(fixture.typed == ["kept"])
        #expect(fields(in: fixture) == 0)
    }
}
