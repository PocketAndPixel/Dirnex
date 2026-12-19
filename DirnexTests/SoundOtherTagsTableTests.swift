import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The table itself, in a window, through the keys a person presses (PLAN.md §M46 ▸ Slice 14).
@MainActor
@Suite("The other tags' table")
struct SoundOtherTagsTableTests {
    @Test("+ starts a new tag in its name, and Tab goes on to its value and then to +")
    func adding() throws {
        let table = try OtherTagsWindow()
        table.editor.addTag(nil)
        #expect(table.focus == "0,0")
        try table.type("bpm")
        try table.tab()
        #expect(table.focus == "1,0")
        #expect(try table.cell(0, 0).stringValue == "BPM", "as the file will list it")
        try table.type("120")
        try table.tab()
        #expect(table.focus == "add")
        #expect(table.editor.tags.rows.map(\.name) == ["BPM"])
        #expect(table.editor.tags.rows.map(\.value) == ["120"])
    }

    @Test("Tab and ⇧Tab walk the cells, and Return ends an edit at the table")
    func walking() throws {
        let table = try OtherTagsWindow(adding: [("Mood", "Calm"), ("Key", "Am")])
        table.editor.edit(.name, at: 0)
        for expected in ["1,0", "0,1", "1,1", "add"] {
            try table.tab()
            #expect(table.focus == expected)
        }
        table.editor.edit(.value, at: 1)
        for expected in ["0,1", "1,0", "0,0", "table"] {
            try table.backtab()
            #expect(table.focus == expected)
        }
        table.editor.edit(.value, at: 1)
        let text = try #require(table.window.firstResponder as? NSTextView)
        // Answered for the field, which would pass the key on to the sheet's Save.
        #expect(try table.editor.control(
            table.cell(1, 1),
            textView: text,
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        ))
        #expect(table.focus == "table" && table.editor.tableView.selectedRow == 1)
    }

    @Test(
        "Space edits the selected tag's value, Return leaves it be, and Delete takes the selected away"
    )
    func tableKeys() throws {
        let table = try OtherTagsWindow(adding: [("Mood", "Calm"), ("Key", "Am"), ("Cue", "1")])
        let view = table.editor.tableView
        table.window.makeFirstResponder(view)
        #expect(view.selectedRow == 0, "the focus lands on a tag")
        view.selectRowIndexes([1], byExtendingSelection: false)
        try table.press("\r", code: 36)
        #expect(table.focus == "table")
        try table.press(" ", code: 49)
        #expect(table.focus == "1,1")
        table.window.makeFirstResponder(view)
        view.selectRowIndexes([0, 1], byExtendingSelection: false)
        try table.press("\u{7F}", code: 51)
        #expect(table.editor.tags.rows.map(\.name) == ["Cue"])
        #expect(view.numberOfRows == 1 && view.selectedRow == 0)
        try table.press("\u{7F}", code: 51)
        #expect(table.editor.tags.rows.isEmpty && !table.editor.removeButton.isEnabled)
        try table.press("\u{7F}", code: 51)
    }

    @Test(
        "A press goes to the table for a tag that is not selected, and into the cell of one that is"
    )
    func presses() throws {
        let table = try OtherTagsWindow(adding: [("Mood", "Calm"), ("Key", "Am")])
        let view = table.editor.tableView
        let cells = try [table.cell(1, 0), table.cell(1, 1)]
        #expect(cells.allSatisfy { view.pressTarget($0) === view })
        view.selectRowIndexes([1], byExtendingSelection: false)
        #expect(view.pressTarget(cells[0]) === view && view.pressTarget(cells[1]) === cells[1])
        #expect(view.pressTarget(view) === view)
    }

    @Test("Escape puts a cell back as it was, and leaves the rest of the edit")
    func escape() throws {
        let table = try OtherTagsWindow(adding: [("Mood", "Calm"), ("Key", "Am")])
        table.editor.edit(.value, at: 0)
        try table.type("Bri")
        try table.type("ght")
        #expect(table.editor.tags.rows[0].value == "Bright")
        try table.press("\u{1B}", code: 53)
        #expect(table.focus == "table" && table.editor.tableView.selectedRow == 0)
        #expect(table.editor.tags.rows.map(\.value) == ["Calm", "Am"])
        #expect(try table.cell(1, 0).stringValue == "Calm")

        table.editor.edit(.name, at: 1)
        try table.type("title")
        #expect(!table.editor.isValid)
        try table.press("\u{1B}", code: 53)
        #expect(table.editor.isValid && table.editor.note.isHidden)
        #expect(try table.editor.tags.rows[1].name == "Key" && table.cell(0, 1).stringValue == "Key")

        // An edit that typed nothing has nothing to take back.
        table.editor.edit(.name, at: 0)
        try table.press("\u{1B}", code: 53)
        #expect(table.focus == "table" && table.editor.tags.rows[0].name == "Mood")
    }

    @Test("− takes away the tag being typed in")
    func removingWhileTyping() throws {
        let table = try OtherTagsWindow(adding: [("Mood", "Calm"), ("Key", "Am")])
        table.editor.edit(.value, at: 0)
        try table.type("Bright")
        table.editor.removeTags(nil)
        #expect(table.editor.tags.rows.map(\.name) == ["Key"])
        #expect(table.editor.tags.rows.map(\.value) == ["Am"], "the typing went with its tag")
        #expect(table.focus == "table")
    }

    @Test(
        "A line break in a value moves the edit to the box under the table, which keeps every break"
    )
    func lines() throws {
        let table = try OtherTagsWindow(adding: [("Lyrics", "One"), ("Key", "Am")])
        let editor = table.editor
        editor.edit(.value, at: 0)
        table.window.layoutIfNeeded()
        let pasteboard = NSPasteboard.withUniqueName()
        pasteboard.clearContents()
        pasteboard.setString("First line\nSecond\n\nFourth", forType: .string)
        #expect(
            try #require(table.window.firstResponder as? NSTextView).readSelection(from: pasteboard)
        )
        #expect(table.focus == "lines" && !editor.linesField.isHidden)
        #expect(editor.linesView.string == "First line\nSecond\n\nFourth")
        #expect(editor.linesView.selectedRange().location == 25, "the caret goes along")
        #expect(try table.cell(1, 0).stringValue == "First line Second Fourth")
        #expect(try !table.cell(1, 0).isEditable && table.cell(0, 0).isEditable)

        try table.type("!\nFifth")
        #expect(editor.tags.rows[0].value == "First line\nSecond\n\nFourth!\nFifth")
        #expect(try table.cell(1, 0).stringValue == "First line Second Fourth! Fifth")

        // Another tag has no box, and coming back brings the text.
        editor.tableView.selectRowIndexes([1], byExtendingSelection: false)
        #expect(editor.linesField.isHidden && editor.linesRow == nil)
        editor.edit(.value, at: 0)
        #expect(table.focus == "lines" && editor.linesView.string == editor.tags.rows[0].value)

        // Down to one line it stays put until its row is left, and is a plain cell from then on.
        editor.linesView.string = "One line"
        editor.linesView.didChangeText()
        #expect(table.focus == "lines" && editor.tags.rows[0].value == "One line")
        editor.tableView.selectRowIndexes([1], byExtendingSelection: false)
        editor.edit(.value, at: 0)
        #expect(table.focus == "1,0" && editor.linesField.isHidden)
    }

    @Test(
        "The box comes into sight whole under a pane's fold, and the note stays beside the buttons"
    )
    func inSight() throws {
        let (folder, song) = try SoundMetadataEditingTests.copy(
            "Sound/lavf-tagged.flac",
            as: "song.flac"
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try SoundOtherTagsEditor(
            #require(SoundMetadataSave.otherTags(fileAt: song.path))
        )
        let spacer = NSView()
        spacer.heightAnchor.constraint(equalToConstant: 300).isActive = true
        let view = editor.makeView(width: 410)
        let pane = try #require(AttributeRow.pane([spacer, view], width: 480) as? NSScrollView)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = pane
        window.layoutIfNeeded()

        editor.edit(.value, at: 0)
        let text = try #require(window.firstResponder as? NSTextView)
        text.setSelectedRange(NSRange(location: text.string.utf16.count, length: 0))
        text.insertNewlineIgnoringFieldEditor(nil)
        #expect(window.firstResponder === editor.linesView)
        let document = try #require(pane.documentView)
        let box = editor.linesField.convert(editor.linesField.bounds, to: document)
        #expect(box.height == 110 && pane.contentView.documentVisibleRect.contains(box))

        SoundOtherTagsEditingTests.type("Оценка", into: .name, at: 0, of: editor)
        window.layoutIfNeeded()
        let note = editor.note.alignmentRect(
            forFrame: editor.note.convert(editor.note.bounds, to: view)
        )
        let button = editor.addButton.convert(editor.addButton.bounds, to: view)
        #expect(!editor.note.isHidden && note.minX > button.maxX && note.maxX <= 410)
        #expect(abs(note.midY - button.midY) < 1 && note.height < 45, "two or three lines")
    }

    @Test("⌥Return in a value goes on in the box")
    func optionReturn() throws {
        let table = try OtherTagsWindow(adding: [("Lyrics", "One")])
        table.editor.edit(.value, at: 0)
        try table.press("\r", code: 36, .option)
        #expect(table.focus == "lines" && table.editor.tags.rows[0].value == "\n")
        try table.type("Two")
        #expect(table.editor.tags.rows[0].value == "\nTwo")
    }

    @Test("A name left as read keeps its spelling, and one typed is listed as the file will")
    func spelling() throws {
        let (folder, song) = try SoundMetadataEditingTests.copy(
            "Sound/lavf-tagged.flac",
            as: "song.flac"
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let editor = try SoundOtherTagsEditor(
            #require(SoundMetadataSave.otherTags(fileAt: song.path))
        )
        _ = editor.makeView(width: 410)
        SoundOtherTagsEditingTests.type(" ISRC ", into: .name, at: 0, of: editor)
        #expect(editor.tags.rows[0].name == "ISRC" && !editor.hasChanges)
    }

    @Test("Every problem has a sentence of its own")
    func sentences() {
        let problems: [SoundOtherTags.Problem] = [
            .noName,
            .nameHasField,
            .nameTaken,
            .nameNotAllowed
        ]
        let sentences = problems.map { SoundOtherTagsEditor.sentence($0, name: "MOOD") }
        #expect(Set(sentences).count == problems.count && sentences.allSatisfy { !$0.isEmpty })
    }
}

// MARK: - The window

/// The table over the tags of a copied fixture, in a window of its own.
@MainActor
private struct OtherTagsWindow {
    let editor: SoundOtherTagsEditor
    let window: NSWindow

    init(_ fixture: String = "Sound/lavf-tagged.m4a", adding tags: [(String, String)] = []) throws {
        let (folder, song) = try SoundMetadataEditingTests.copy(fixture, as: "song")
        defer { try? FileManager.default.removeItem(at: folder) }
        editor = try SoundOtherTagsEditor(
            #require(SoundMetadataSave.otherTags(fileAt: song.path))
        )
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 400),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let view = editor.makeView(width: 410)
        view.translatesAutoresizingMaskIntoConstraints = false
        let content = try #require(window.contentView)
        content.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: content.topAnchor),
            view.leadingAnchor.constraint(equalTo: content.leadingAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        while editor.tags.rows.first != nil {
            editor.tableView.selectRowIndexes([0], byExtendingSelection: false)
            editor.removeTags(nil)
        }
        for (name, value) in tags { SoundOtherTagsEditingTests.add(name, value, to: editor) }
        window.makeFirstResponder(nil)
        editor.tableView.deselectAll(nil)
        content.layoutSubtreeIfNeeded()
    }

    /// The cell being typed in, as its column and row.
    var focus: String {
        if window.firstResponder === editor.tableView { return "table" }
        if window.firstResponder === editor.linesView { return "lines" }
        if window.firstResponder === editor.addButton { return "add" }
        guard let text = window.firstResponder as? NSTextView,
              let field = text.delegate as? NSTextField
        else { return "none" }
        return "\(editor.tableView.column(for: field)),\(editor.tableView.row(for: field))"
    }

    func press(_ characters: String, code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: characters,
            charactersIgnoringModifiers: characters,
            isARepeat: false,
            keyCode: code
        ))
        window.firstResponder?.keyDown(with: event)
    }

    func type(_ text: String) throws {
        try #require(window.firstResponder as? NSTextView)
            .insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    }

    func tab() throws { try press("\t", code: 48) }
    func backtab() throws { try press("\u{19}", code: 48, .shift) }

    func cell(_ column: Int, _ row: Int) throws -> NSTextField {
        let cell = editor.tableView.view(atColumn: column, row: row, makeIfNecessary: true)
        return try #require((cell as? NSTableCellView)?.textField)
    }
}
