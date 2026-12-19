import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Audio tab changing a song's other tags (PLAN.md §M46 ▸ Slice 14): the table it offers, when
/// Save is live, and Save writing the tags changed, added and taken away in each form, as one undo.
@MainActor
@Suite("Get Info edits a song's other tags")
struct SoundOtherTagsEditingTests {
    private typealias Song = SoundMetadataEditingTests

    nonisolated static let songs = [
        ("Sound/lavf-tagged.flac", "song.flac"),
        ("Sound/lame-vbr.mp3", "song.mp3"),
        ("Sound/lavf-tagged.m4a", "song.m4a")
    ]

    @Test(
        "A song that can be changed gets the table whether or not it has other tags",
        arguments: songs
    )
    func offered(fixture: String, name: String) async throws {
        let (folder, song) = try Song.copy(fixture, as: name)
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Song.controller(for: song)
        let editor = try await Song.editor(of: controller)
        let other = try #require(editor.otherTags)

        #expect(try other.tags.original == Song.tags(song).other)
        #expect(controller.mediaTagTable == nil, "the read-only table is for other songs")
        #expect(other.linesField.isHidden && other.note.isHidden)
        #expect(!other.removeButton.isEnabled && other.addButton.isEnabled)
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)
    }

    @Test("Save changes one tag, adds another and takes it all back with one undo", arguments: songs)
    func saved(fixture: String, name: String) async throws {
        let (folder, song) = try Song.copy(fixture, as: name)
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Song.controller(for: song, undoIn: folder)
        let other = try #require(try await Song.editor(of: controller).otherTags)

        Self.add("bpm", "120", to: other)
        Self.add("My Rating", "Five stars,\nmade up", to: other)
        #expect(controller.saveButton?.isEnabled == true)
        let original = try Data(contentsOf: song)
        let read = other.tags.original
        let record = try await Song.save(controller)

        let tags = try Song.tags(song)
        let bpm = name.hasSuffix(".flac") ? "bpm" : "BPM"
        #expect(Set(tags.other.map(\.name)) == Set(read.map(\.name) + [bpm, "My Rating"]), "\(name)")
        #expect(tags.other.first { $0.name == bpm }?.value == "120")
        #expect(tags.other.first { $0.name == "My Rating" }?.value == "Five stars,\nmade up")
        #expect(tags.title?.isEmpty == false, "the fields stay")

        // A second sheet: one tag changed, the other taken away.
        // Its undo copies go in a store of their own, since a test's store counts no copy as in use and the
        // second would clear the first's.
        let again = try Song.controller(for: song, undoIn: folder.appending(path: "second"))
        let edit = try #require(try await Song.editor(of: again).otherTags)
        let row = try #require(edit.tags.rows.firstIndex { $0.name == bpm })
        Self.type("121", into: .value, at: row, of: edit)
        let gone = try #require(edit.tags.rows.firstIndex { $0.name == "My Rating" })
        edit.tableView.selectRowIndexes([gone], byExtendingSelection: false)
        edit.removeTags(nil)
        let between = try Data(contentsOf: song)
        let second = try await Song.save(again)
        let after = try Song.tags(song).other
        #expect(after.first { $0.name == bpm }?.value == "121")
        #expect(
            after.count == read.count + 1 && !after.contains { $0.name == "My Rating" },
            "\(name)"
        )

        #expect(UndoJournal.revert(second, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: song) == between)
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: song) == original)
    }

    @Test("Save is off while a tag has no name or one the song cannot take, and the note says why")
    func problems() async throws {
        let (folder, flac) = try Song.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Song.controller(for: flac)
        let other = try #require(try await Song.editor(of: controller).otherTags)

        other.addTag(nil)
        let row = other.tags.rows.count - 1
        #expect(
            controller.saveButton?.isEnabled == false && other.note.isHidden,
            "an empty row is nothing"
        )
        Self.type("A value", into: .value, at: row, of: other)
        #expect(controller.saveButton?.isEnabled == false)
        #expect(other.note.stringValue == SoundOtherTagsEditor.sentence(.noName, name: ""))
        #expect(!other.note.isHidden && other.note.textColor == .systemOrange)

        Self.type("title", into: .name, at: row, of: other)
        #expect(controller.saveButton?.isEnabled == false)
        #expect(
            other.note.stringValue == SoundOtherTagsEditor.sentence(.nameHasField, name: "title")
        )
        Self.type("Оценка", into: .name, at: row, of: other)
        #expect(other.note.stringValue == SoundOtherTagsEditor.sentence(.nameNotAllowed, name: ""))
        Self.type("RATING", into: .name, at: row, of: other)
        #expect(controller.saveButton?.isEnabled == true && other.note.isHidden)

        other.removeTags(nil)
        #expect(controller.saveButton?.isEnabled == false, "the tags as read")
    }

    @Test("An M4A says a name is taken, and a row emptied of its value frees it")
    func nameTaken() async throws {
        let (folder, song) = try Song.copy("Sound/lavf-tagged.m4a", as: "song.m4a")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Song.controller(for: song)
        let other = try #require(try await Song.editor(of: controller).otherTags)
        Self.add("Mood", "Calm", to: other)
        Self.add("MOOD", "Bright", to: other)
        #expect(other.note.stringValue == SoundOtherTagsEditor.sentence(.nameTaken, name: "MOOD"))
        #expect(controller.saveButton?.isEnabled == false)
        Self.type("", into: .value, at: other.tags.rows.count - 2, of: other)
        #expect(controller.saveButton?.isEnabled == true && other.note.isHidden)
    }

    // MARK: - Gestures

    /// Types into a cell as its field reports it, without a window.
    static func type(
        _ text: String,
        into column: SoundOtherTagsEditor.Column,
        at row: Int,
        of editor: SoundOtherTagsEditor
    ) {
        let index = column == .name ? 0 : 1
        let cell = editor.tableView.view(atColumn: index, row: row, makeIfNecessary: true)
        guard let field = (cell as? NSTableCellView)?.textField else {
            Issue.record("no cell at \(row)")
            return
        }
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        editor.controlTextDidEndEditing(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
    }

    static func add(_ name: String, _ value: String, to editor: SoundOtherTagsEditor) {
        editor.addTag(nil)
        let row = editor.tags.rows.count - 1
        type(name, into: .name, at: row, of: editor)
        type(value, into: .value, at: row, of: editor)
    }
}
