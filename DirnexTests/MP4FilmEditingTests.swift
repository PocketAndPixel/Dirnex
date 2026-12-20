import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Video tab changing an MP4 or a MOV (PLAN.md §M46 ▸ Slice 7, the app pass): the fields it
/// offers, when Save is live, Save writing in place, at the end, or with the header moved to the end, one
/// undo taking each back, and what a failed save says.
@MainActor
@Suite("Get Info edits an MP4 film")
struct MP4FilmEditingTests {
    // MARK: - The tab

    @Test("An MP4's Video tab offers its title, and the selected track's name, language and Enabled")
    func offered() async throws {
        let (folder, film) = try Self.copy("MP4/lavf-hevc-hdr.mp4", as: "clip.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        let read = try Self.metadata(film)
        let controller = try Self.controller(for: film)
        let editor = try await Self.editor(of: controller)

        #expect(editor.original == .mp4(read))
        #expect(editor.titleField.stringValue == "Test Pattern")
        #expect(editor.flagBoxes.count == 1, "Enabled alone, in place of Matroska's four")
        #expect((editor.flagBoxes[0].state == .on) == read.tracks[0].isEnabled)
        #expect(!editor.hasChanges)
        #expect(controller.saveButton?.isEnabled == false)

        editor.table.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(editor.languageField.stringValue == "ru")
    }

    @Test("An emptied language is no language, Enabled shows in the row, and Save waits for a tag")
    func saveState() async throws {
        let (folder, film) = try Self.copy("MP4/lavf-hevc-hdr.mp4", as: "clip.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        let read = try Self.metadata(film)
        let controller = try Self.controller(for: film)
        let editor = try await Self.editor(of: controller)
        editor.table.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        Self.type("", into: editor.languageField, of: editor)
        #expect(editor.working.language(at: 1) == nil)
        #expect(editor.hasChanges, "a track that had a language gets und")
        #expect(editor.isValid)
        #expect(controller.saveButton?.isEnabled == true)

        Self.type("fr_CA", into: editor.languageField, of: editor)
        #expect(!editor.isValid)
        #expect(controller.saveButton?.isEnabled == false)

        Self.type("rus", into: editor.languageField, of: editor)
        #expect(!editor.hasChanges, "one spelling of the language it had")

        editor.flagBoxes[0].performClick(nil)
        #expect(editor.working.flags(at: 1) == [!read.tracks[1].isEnabled])
        #expect(
            editor.table.tracks[1].isEnabled == !read.tracks[1].isEnabled,
            "the row shows it as edited"
        )
        #expect(controller.saveButton?.isEnabled == true)
        editor.flagBoxes[0].performClick(nil)
        #expect(!editor.hasChanges)
    }

    // MARK: - Save

    @Test("A language and Enabled are written in place, and one undo takes them back")
    func saveInPlace() async throws {
        let (folder, film) = try Self.copy("MP4/lavf-hevc-hdr.mp4", as: "clip.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: film)
        let read = try Self.metadata(film)
        let controller = try Self.controller(for: film, undoIn: folder)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        let editor = try await Self.editor(of: controller)

        editor.table.tableView.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        Self.type("de", into: editor.languageField, of: editor)
        editor.flagBoxes[0].performClick(nil)
        controller.saveAttributes(nil)
        let record = try await Self.record(in: { records })

        guard case .restorePatchedFile = record.steps.last else {
            Issue.record("not written in place: \(record.steps)")
            return
        }
        let saved = try Self.metadata(film)
        #expect(saved.tracks[2].language == "de")
        #expect(saved.tracks[2].isEnabled == !read.tracks[2].isEnabled)
        #expect(saved.title == read.title)
        #expect(try Data(contentsOf: film).count == original.count)

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: film) == original)
    }

    @Test(
        "A title with no room beside a header that comes first moves the header to the end, and undoes"
    )
    func saveMoved() async throws {
        let (folder, film) = try Self.copy("MP4/lavf-hevc-hdr.mp4", as: "clip.mp4")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: film)
        let controller = try Self.controller(for: film, undoIn: folder)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        let editor = try await Self.editor(of: controller)

        Self.type("A made-up title, longer than the room", into: editor.titleField, of: editor)
        editor.table.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        Self.type("Dubbed", into: editor.nameField, of: editor)
        controller.saveAttributes(nil)
        let record = try await Self.record(in: { records })

        guard case .restoreFileStretch = record.steps.last else {
            Issue.record("no stretch to undo: \(record.steps)")
            return
        }
        let saved = try Self.metadata(film)
        #expect(saved.title == "A made-up title, longer than the room")
        #expect(saved.tracks[1].name == "Dubbed")
        let data = try Data(contentsOf: film)
        #expect(data.count > original.count)
        #expect(
            data[36..<40] == Data("free".utf8),
            "the old header, past the 32-byte ftyp, left as room"
        )

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: film) == original)
    }

    @Test("A MOV whose header is last grows at the end, and one undo shrinks it back")
    func saveAtEnd() async throws {
        let (folder, film) = try Self.copy("MP4/lavf-text.mov", as: "clip.mov")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: film)
        let controller = try Self.controller(for: film, undoIn: folder)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        let editor = try await Self.editor(of: controller)

        Self.type("Новое название", into: editor.titleField, of: editor)
        controller.saveAttributes(nil)
        let record = try await Self.record(in: { records })

        guard case .restoreFileStretch = record.steps.last else {
            Issue.record("no stretch to undo: \(record.steps)")
            return
        }
        #expect(try Self.metadata(film).title == "Новое название")
        #expect(try Data(contentsOf: film).count > original.count)

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: film) == original)
    }

    // MARK: - Words

    @Test(
        "Every way an MP4 save can fail has a sentence of its own, a Matroska film's where it is the same"
    )
    func sentences() {
        let failures: [MP4FilmSave.Failure] = [
            .changedSinceRead, .unreadable, .heldByAnotherApp, .notReadBack,
            .failed(.io(path: .local("/x"), code: EIO))
        ]
        let refusals: [MP4FilmEditRefusal] = [
            .unusualLayout,
            .textTooLong,
            .notALanguage,
            .tracksDiffer
        ]
        let sentences = failures.map { FilmSaveText.mp4Sentence(for: $0, name: "clip.mp4") }
            + refusals.map { FilmSaveText.mp4Sentence(for: .refused($0), name: "clip.mp4") }
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty })
        #expect(
            FilmSaveText.mp4Sentence(for: .changedSinceRead, name: "clip.mp4")
                == FilmSaveText.sentence(
                    for: MatroskaMetadataSave.Failure.changedSinceRead,
                    name: "clip.mp4"
                )
        )
    }
}

/// The films, the controller and the gestures the tests above share.
extension MP4FilmEditingTests {
    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

    /// A folder of its own holding a copy of `fixture` under `name`; the caller removes the folder.
    private static func copy(_ fixture: String, as name: String) throws -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "MP4FilmEdit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try FileManager.default.copyItem(at: fixtures.appending(path: fixture), to: file)
        return (folder, file)
    }

    /// The controller for `url`, keeping what a save moves in an undo store under `folder`.
    private static func controller(for url: URL, undoIn folder: URL? = nil) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        let controller = try AttributesController(snapshot: AttributesSnapshot.read(entry))
        if let folder {
            let store = ArchiveUndoStore(root: folder.appending(path: "undo"))
            controller.metadataUndoCopy = { ComparedFileSave.UndoCopy(store: store, live: []) }
        }
        _ = controller.view
        return controller
    }

    /// The Video tab's editor, once the film has been read off the main thread.
    private static func editor(of controller: AttributesController) async throws -> FilmMetadataEditor {
        for _ in 0..<300 where controller.filmEditor == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.filmEditor)
    }

    /// The one record a Save journals, once it has.
    private static func record(in records: () -> [UndoRecord]) async throws -> UndoRecord {
        for _ in 0..<300 where records().isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(records().count == 1)
        return try #require(records().first)
    }

    private static func type(_ text: String, into field: NSTextField, of editor: FilmMetadataEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    private static func metadata(_ url: URL) throws -> MP4FilmMetadata {
        try MP4FilmMetadata(MP4File(source: FileByteSource(url: url)))
    }
}
