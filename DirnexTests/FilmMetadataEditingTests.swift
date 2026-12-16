import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Video tab changing a Matroska film (PLAN.md §M46 ▸ Slice 4, the app pass): the fields it
/// offers, when Save is live, Save writing the film and the attributes as one undo, and what a failed
/// save says.
@MainActor
@Suite("Get Info edits a Matroska film")
struct FilmMetadataEditingTests {
    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

    /// A copy of a fixture in a folder of its own; the caller removes the folder.
    private static func copy(_ fixture: String, as name: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "FilmEdit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let film = folder.appending(path: name)
        try FileManager.default.copyItem(at: fixtures.appending(path: fixture), to: film)
        return film
    }

    private static func film() throws -> URL {
        try copy("Matroska/lavf-hevc-hdr.mkv", as: "clip.mkv")
    }

    private static func controller(for url: URL) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        let controller = try AttributesController(snapshot: AttributesSnapshot.read(entry))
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

    private static func type(_ text: String, into field: NSTextField, of editor: FilmMetadataEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    private static func metadata(_ url: URL) throws -> MatroskaMetadata {
        try MatroskaMetadata(MatroskaFile(source: FileByteSource(url: url)))
    }

    // MARK: - The tab

    @Test(
        "A Matroska film's Video tab offers its title and the selected track's fields; an MP4's does not"
    )
    func offered() async throws {
        let film = try Self.film()
        defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        let controller = try Self.controller(for: film)
        let editor = try await Self.editor(of: controller)

        #expect(editor.titleField.stringValue == "Test Pattern")
        #expect(editor.original.tracks.count == 3)
        #expect(editor.table.tableView.selectedRow == 0, "the first track's fields show at once")
        #expect(editor.flagBoxes.count == 4)
        #expect(!editor.hasChanges)
        #expect(controller.saveButton?.isEnabled == false)

        editor.table.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        #expect(editor.languageField.stringValue == "ru")

        let mp4 = try Self.copy("MP4/lavf-hevc-hdr.mp4", as: "clip.mp4")
        defer { try? FileManager.default.removeItem(at: mp4.deletingLastPathComponent()) }
        let other = try Self.controller(for: mp4)
        for _ in 0..<300 where other.mediaTrackTable == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(other.mediaTrackTable != nil)
        #expect(other.filmEditor == nil)
    }

    @Test("Save goes live with a film edit, and off while a language is not a tag")
    func saveState() async throws {
        let film = try Self.film()
        defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        let controller = try Self.controller(for: film)
        let editor = try await Self.editor(of: controller)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        #expect(editor.hasChanges)
        #expect(controller.saveButton?.isEnabled == true)

        Self.type("fr_CA", into: editor.languageField, of: editor)
        #expect(!editor.isValid)
        #expect(controller.saveButton?.isEnabled == false)
        #expect(
            editor.table.tracks[0].language == nil,
            "the row names no language the field refuses"
        )

        Self.type("fr-ca", into: editor.languageField, of: editor)
        #expect(editor.working.tracks[0].language == "fr-CA")
        #expect(controller.saveButton?.isEnabled == true)
        #expect(editor.table.tracks[0].language == "fr-CA", "the row shows its track as edited")

        Self.type("Test Pattern", into: editor.titleField, of: editor)
        Self.type("und", into: editor.languageField, of: editor)
        #expect(!editor.hasChanges, "back as it was read")
        #expect(controller.saveButton?.isEnabled == false)
    }

    // MARK: - Save

    @Test(
        "Save writes the title and a track's name, language and flag, and one undo takes them back"
    )
    func save() async throws {
        let film = try Self.film()
        defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        let original = try Data(contentsOf: film)
        let controller = try Self.controller(for: film)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        let editor = try await Self.editor(of: controller)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        editor.table.tableView.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        Self.type("Commentary", into: editor.nameField, of: editor)
        Self.type("de-CH", into: editor.languageField, of: editor)
        editor.flagBoxes[2].performClick(nil)
        controller.saveAttributes(nil)
        for _ in 0..<300 where records.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        let record = try #require(records.first)
        #expect(records.count == 1)
        #expect(record.label == .changeAttributes)
        guard case .restorePatchedFile = record.steps.last else {
            Issue.record("no film step: \(record.steps)")
            return
        }
        let saved = try Self.metadata(film)
        #expect(saved.title == "A made-up title")
        #expect(saved.tracks[2].name == "Commentary")
        #expect(saved.tracks[2].language == "de-CH")
        #expect(saved.tracks[2].isCommentary)

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: film) == original)
    }

    @Test(
        "A film edit saved with a Modified date is one record, the film's step last, and undoes whole"
    )
    func saveWithDate() async throws {
        let film = try Self.film()
        defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        let original = try Data(contentsOf: film)
        let stamp = try #require(FileStamp.current(ofFileAt: film.path))
        let controller = try Self.controller(for: film)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        let editor = try await Self.editor(of: controller)
        let date = Date(timeIntervalSince1970: 1_400_000_000.5)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        controller.working.modificationDate = date
        controller.saveAttributes(nil)
        for _ in 0..<300 where records.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }

        let record = try #require(records.first)
        #expect(record.steps.count == 2)
        guard case .restoreAttributes = record.steps.first, case .restorePatchedFile = record.steps.last else {
            Issue.record("steps out of order: \(record.steps)")
            return
        }
        let kept = try FileAttributeIO.read(at: .local(film.path)).attributes.modificationDate
        #expect(abs(kept.timeIntervalSince(date)) < 0.000_001, "the date the panel set wins")
        #expect(try Self.metadata(film).title == "A made-up title")

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: film) == original)
        #expect(FileStamp.current(ofFileAt: film.path) == stamp)
    }

    @Test(
        "A rewrite the user said yes to goes to the queue with the film as the Save left it and the date it set"
    )
    func rewriteQueued() async throws {
        let film = try Self.film()
        defer { try? FileManager.default.removeItem(at: film.deletingLastPathComponent()) }
        let controller = try Self.controller(for: film)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        var queued: [(MatroskaRewriteJob, FileEntry)] = []
        controller.enqueueFilmRewrite = { queued.append(($0, $1)) }
        let editor = try await Self.editor(of: controller)
        var edited = editor.working
        edited.title = String(repeating: "A made-up title. ", count: 400)
        let date = Date(timeIntervalSince1970: 1_400_000_000.5)
        controller.working.modificationDate = date

        controller.commitAttributes(nil, metadata: .rewrite(edited))

        let (job, entry) = try #require(queued.first)
        #expect(queued.count == 1)
        #expect(entry.path == .local(film.path))
        #expect(job.path == film.path && job.edited == edited)
        #expect(job.modified == date)
        #expect(
            job.witness == ArchiveUndoWitness.current(ofFileAt: film.path),
            "the film as the Save left it"
        )
        #expect(records.count == 1, "the date's own undo, journaled at once")
        #expect(try Self.metadata(film).title == "Test Pattern", "the film waits for the queue")
    }

    // MARK: - Words

    @Test("Every way a film save can fail has a sentence of its own, but a Stop")
    func sentences() {
        let failures: [MatroskaMetadataSave.Failure] = [
            .changedSinceRead, .unreadable, .heldByAnotherApp, .notReadBack,
            .failed(.io(path: .local("/x"), code: EIO))
        ]
        let refusals: [MatroskaEditRefusal] = [
            .checksummed, .tracksDiffer, .textTooLong, .unknownSize, .clusterPositions, .noClusters,
            .malformed, .unusualLayout
        ]
        let sentences = failures.compactMap { FilmSaveText.sentence(for: $0, name: "clip.mkv") }
            + refusals.map { FilmSaveText.sentence(for: .refused($0), name: "clip.mkv") ?? "" }
        #expect(sentences.count == failures.count + refusals.count)
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty })
        #expect(FilmSaveText.sentence(for: .cancelled, name: "clip.mkv") == nil)
    }

    @Test("A tag is named in words beside it")
    func languageNames() {
        let english = Locale(identifier: "en")
        #expect(FilmMetadataEditor.languageName("fr-CA", in: english) == "French (Canada)")
        #expect(FilmMetadataEditor.languageName("de", in: english) == "German")
    }

    @Test("A film rewrite reports through the window's own tail, not through its gesture")
    func rewriteKind() {
        let kind = FileOperation.Kind.matroskaRewrite(
            MatroskaRewriteJob(path: "/tmp/clip.mkv", edited: MatroskaMetadata(), witness: nil)
        )
        #expect(!BrowserWindowController.reportsToItsGesture(kind))
        #expect(!BrowserWindowController.isPack(kind))
    }
}
