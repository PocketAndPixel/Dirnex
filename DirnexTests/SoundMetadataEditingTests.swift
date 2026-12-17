import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Audio tab changing a song (PLAN.md §M46 ▸ Slice 6, the app pass): the fields it offers,
/// when Save is live, and Save writing the song and the attributes as one undo, read back through the
/// core. The songs are the core's fixtures, copied, and their tags made up.
@MainActor
@Suite("Get Info edits a song")
struct SoundMetadataEditingTests {
    // MARK: - The tab

    @Test(
        "A FLAC, an MP3 and an M4A get their tags as fields; a WMA and Matroska sound keep their rows"
    )
    func offered() async throws {
        let (folder, flac) = try Self.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Self.controller(for: flac)
        let editor = try await Self.editor(of: controller)

        #expect(editor.titleField.stringValue == "Третий трек")
        #expect(editor.artistField.stringValue == "The Example Ensemble")
        #expect(editor.albumArtistField.stringValue == "Various Examples")
        #expect(editor.trackField.stringValue == "3" && editor.trackCountField.stringValue == "12")
        #expect(editor.discField.stringValue == "1" && editor.discCountField.stringValue == "2")
        #expect(editor.dateField.stringValue == "2024-05-17")
        #expect(editor.genreField.stringValue == "Chamber Music")
        #expect(editor.composerField.stringValue == "A. Composer")
        #expect(editor.commentView.string == "Made for Dirnex's tests")
        #expect(editor.dateNote.stringValue == SoundMetadataEditor.dateHint)
        #expect(editor.dateNote.textColor == .secondaryLabelColor)
        #expect(editor.trackNote.stringValue.isEmpty && editor.discNote.stringValue.isEmpty)
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)
        #expect(
            controller.soundFields?.last?.value == "2024 Example Records",
            "the copyright stays a row"
        )

        for (fixture, name) in [
            ("Sound/lame-vbr.mp3", "song.mp3"),
            ("Sound/lavf-tagged.m4a", "song.m4a")
        ] {
            let (folder, song) = try Self.copy(fixture, as: name)
            defer { try? FileManager.default.removeItem(at: folder) }
            let editor = try await Self.editor(of: Self.controller(for: song))
            #expect(editor.titleField.stringValue.hasPrefix("Track "), "\(name)")
        }
        for (fixture, name) in [
            ("ASF/lavf-wmav2.wma", "song.wma"),
            ("Matroska/lavf-hevc-hdr.mkv", "song.mka")
        ] {
            let (folder, song) = try Self.copy(fixture, as: name)
            defer { try? FileManager.default.removeItem(at: folder) }
            let other = try Self.controller(for: song)
            for _ in 0..<300 where other.soundFields == nil {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(other.soundFields != nil && other.soundEditor == nil, "\(name)")
        }
    }

    @Test("Save goes live with an edit, and off while a number or the date is not one the tags hold")
    func saveState() async throws {
        let (folder, flac) = try Self.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Self.controller(for: flac)
        let editor = try await Self.editor(of: controller)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        #expect(controller.saveButton?.isEnabled == true)

        Self.type("3a", into: editor.trackField, of: editor)
        #expect(editor.trackProblem == .notNumber && controller.saveButton?.isEnabled == false)
        #expect(editor.trackNote.textColor == .systemOrange && !editor.trackNote.stringValue.isEmpty)
        Self.type("", into: editor.trackField, of: editor)
        #expect(
            editor.trackProblem == .countWithoutNumber && controller.saveButton?.isEnabled == false
        )
        Self.type("4", into: editor.trackField, of: editor)
        #expect(editor.trackProblem == nil && editor.trackNote.stringValue.isEmpty)
        #expect(controller.saveButton?.isEnabled == true)

        Self.type("May 2024", into: editor.dateField, of: editor)
        #expect(!editor.dateIsValid && controller.saveButton?.isEnabled == false)
        #expect(editor.dateNote.textColor == .systemOrange)
        Self.type("2024-13-01", into: editor.dateField, of: editor)
        #expect(!editor.dateIsValid)
        Self.type("1999", into: editor.dateField, of: editor)
        #expect(editor.dateIsValid && controller.saveButton?.isEnabled == true)
        #expect(editor.dateNote.textColor == .secondaryLabelColor)

        Self.type("Третий трек ", into: editor.titleField, of: editor)
        Self.type("03", into: editor.trackField, of: editor)
        Self.type("2024-05-17", into: editor.dateField, of: editor)
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false, "the tags as read")
    }

    // MARK: - Save

    @Test(
        "Save writes a FLAC's tags in place, the core reads them back, and one undo takes them back"
    )
    func saveFLAC() async throws {
        let (folder, flac) = try Self.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: flac)
        let inode = try FileManager.default.attributesOfItem(atPath: flac.path)[.systemFileNumber] as? Int
        let controller = try Self.controller(for: flac, undoIn: folder)
        let editor = try await Self.editor(of: controller)

        Self.type("Четвёртый трек", into: editor.titleField, of: editor)
        Self.type("Another Ensemble", into: editor.artistField, of: editor)
        Self.type("", into: editor.albumArtistField, of: editor)
        Self.type("4", into: editor.trackField, of: editor)
        Self.type("2", into: editor.discField, of: editor)
        Self.type("1999", into: editor.dateField, of: editor)
        Self.type("Ambient", into: editor.genreField, of: editor)
        editor.commentView.string = "Two lines,\nmade up."
        editor.commentView.didChangeText()
        let record = try await Self.save(controller)

        guard case .restorePatchedFile = record.steps.last else {
            Issue.record("no journaled song step: \(record.steps)")
            return
        }
        let tags = try Self.tags(flac)
        #expect(tags.title == "Четвёртый трек" && tags.artist == "Another Ensemble")
        #expect(tags.albumArtist == nil, "a field emptied is taken away")
        #expect(tags.trackNumber == 4 && tags.trackCount == 12)
        #expect(tags.discNumber == 2 && tags.discCount == 2)
        #expect(
            tags.date == "1999" && tags.genre == "Ambient" && tags.comment == "Two lines,\nmade up."
        )
        #expect(tags.composer == "A. Composer" && tags.copyright == "2024 Example Records")
        #expect(tags.other == [MediaTagEntry(name: "ISRC", value: "XX0000000001")])
        #expect(try Data(contentsOf: flac).count == original.count, "into the padding")
        let after = try FileManager.default.attributesOfItem(atPath: flac.path)[.systemFileNumber] as? Int
        #expect(after == inode, "the same file")

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: flac) == original)
    }

    @Test("An MP3 whose tag has no room is written whole, and its undo puts the old file back")
    func saveMP3Whole() async throws {
        let (folder, mp3) = try Self.copy("Sound/lame-vbr.mp3", as: "song.mp3")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: mp3)
        let controller = try Self.controller(for: mp3, undoIn: folder)
        let editor = try await Self.editor(of: controller)

        Self.type("Track Five, Remastered in 2024", into: editor.titleField, of: editor)
        let record = try await Self.save(controller)

        guard case .restoreSavedFile = record.steps.last else {
            Issue.record("no saved-file step: \(record.steps)")
            return
        }
        #expect(try Data(contentsOf: mp3).count > original.count)
        let tags = try Self.tags(mp3)
        #expect(
            tags.title == "Track Five, Remastered in 2024" && tags.artist == "The Example Ensemble"
        )
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: mp3) == original)
    }

    @Test(
        "A song saved with a Modified date is one record, the song's step last, and undoes and redoes whole",
        arguments: [("Sound/lavf-tagged.flac", "song.flac"), ("Sound/lavf-tagged.m4a", "song.m4a")]
    )
    func saveWithDate(fixture: String, name: String) async throws {
        let (folder, song) = try Self.copy(fixture, as: name)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: song)
        let stamp = try #require(FileStamp.current(ofFileAt: song.path))
        let controller = try Self.controller(for: song, undoIn: folder)
        let editor = try await Self.editor(of: controller)
        let date = Date(timeIntervalSince1970: 1_400_000_000.5)

        Self.type("A longer made-up title than the file had", into: editor.titleField, of: editor)
        controller.working.modificationDate = date
        let record = try await Self.save(controller)

        #expect(record.steps.count == 2, "\(name)")
        // The FLAC's edit fits its padding and is journaled; the M4A's `moov` is last and grows.
        let songStepLast = switch record.steps.last {
        case .restorePatchedFile?: name.hasSuffix(".flac")
        case .restoreSavedFile?: name.hasSuffix(".m4a")
        default: false
        }
        guard case .restoreAttributes = record.steps.first, songStepLast else {
            Issue.record("steps out of order: \(record.steps)")
            return
        }
        let kept = try FileAttributeIO.read(at: .local(song.path)).attributes.modificationDate
        #expect(abs(kept.timeIntervalSince(date)) < 0.000_001, "the date the panel set wins")
        let edited = try Data(contentsOf: song)
        #expect(try Self.tags(song).title == "A longer made-up title than the file had")

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded, "\(name)")
        #expect(try Data(contentsOf: song) == original)
        #expect(FileStamp.current(ofFileAt: song.path) == stamp)

        var journal = UndoJournal()
        journal.record(record)
        _ = journal.takeForUndo()
        guard case let .fileOperation(redo)? = journal.redoTop else {
            Issue.record("nothing to redo")
            return
        }
        #expect(UndoJournal.revert(redo, using: LocalBackend()).succeeded, "\(name)")
        #expect(try Data(contentsOf: song) == edited)
        let redone = try FileAttributeIO.read(at: .local(song.path)).attributes.modificationDate
        #expect(abs(redone.timeIntervalSince(date)) < 0.000_001)
    }
}

/// The Audio tab's checks and its words for a failed save (PLAN.md §M46 ▸ Slice 6).
@MainActor
@Suite("Get Info's song editing words")
struct SoundMetadataEditingWordsTests {
    @Test("A date is a year or a whole date in digits")
    func dates() {
        for text in ["1999", "1999-12-31", "2024-02-29", "0001"] {
            #expect(SoundMetadataEditor.isDate(text), "\(text)")
        }
        for text in [
            "99",
            "1999-12",
            "1999-1-31",
            "1999-13-01",
            "1999-12-32",
            "1999/12/31",
            "１９９９",
            "-1999"
        ] {
            #expect(!SoundMetadataEditor.isDate(text), "\(text)")
        }
    }

    @Test("A date in a form the field would refuse stands while it is the file's own")
    func fileDate() {
        let editor = SoundMetadataEditor(
            path: "/x.m4a",
            witness: nil,
            metadata: SoundMetadata(title: "Old", date: "2005-03-01T08:00:00Z")
        )
        _ = editor.makeRows()
        #expect(editor.dateField.stringValue == "2005-03-01T08:00:00Z" && editor.dateIsValid)
        editor.dateField.stringValue = "2005-03-02T08:00:00Z"
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: editor.dateField)
        )
        #expect(!editor.dateIsValid && !editor.isValid && editor.dateNote.textColor == .systemOrange)
    }

    @Test(
        "A position is whole numbers, a count needs its number, and one the file keeps alone stands"
    )
    func positions() {
        let none: (number: Int?, count: Int?) = (nil, nil)
        #expect(SoundMetadataEditor.problem("3", "12", original: none) == nil)
        #expect(SoundMetadataEditor.problem("", "", original: none) == nil)
        #expect(SoundMetadataEditor.problem(" 03 ", "", original: none) == nil)
        #expect(SoundMetadataEditor.problem("3.5", "", original: none) == .notNumber)
        #expect(SoundMetadataEditor.problem("3", "twelve", original: none) == .notNumber)
        #expect(SoundMetadataEditor.problem("", "12", original: none) == .countWithoutNumber)
        #expect(SoundMetadataEditor.problem("0", "12", original: none) == .countWithoutNumber)
        #expect(
            SoundMetadataEditor.problem("", "9", original: (nil, 9)) == nil,
            "as the file has it"
        )
        #expect(SoundMetadataEditor.problem("", "10", original: (nil, 9)) == .countWithoutNumber)
        #expect(SoundMetadataEditor.number("007") == 7 && SoundMetadataEditor.number("") == nil)
    }

    @Test("Every way a song save can fail has a sentence of its own")
    func sentences() {
        let failures: [SoundMetadataSave.Failure] = [
            .changedSinceRead, .unreadable, .heldByAnotherApp, .notReadBack,
            .failed(.io(path: .local("/x"), code: EIO))
        ]
        let refusals: [SoundEditRefusal] = [
            .countWithoutNumber, .numberTooLarge, .textTooLong, .unusualTag, .unusualLayout,
            .tooLargeToWriteWhole
        ]
        let sentences = failures.map { SoundSaveText.sentence(for: $0, name: "song.flac") }
            + refusals.map { SoundSaveText.sentence(for: .refused($0), name: "song.flac") }
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty })
    }
}

// MARK: - Songs

/// The songs, the controller and the gestures the tests above share.
extension SoundMetadataEditingTests {
    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

    /// A folder of its own holding a copy of `fixture` under `name`; the caller removes the folder.
    private static func copy(_ fixture: String, as name: String) throws -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "SoundEdit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try FileManager.default.copyItem(at: fixtures.appending(path: fixture), to: file)
        return (folder, file)
    }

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

    /// The Audio tab's editor, once the song has been read off the main thread.
    private static func editor(of controller: AttributesController) async throws -> SoundMetadataEditor {
        for _ in 0..<300 where controller.soundEditor == nil && controller.soundFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.soundEditor)
    }

    private static func type(_ text: String, into field: NSTextField, of editor: SoundMetadataEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    /// Saves, and waits for the record the Save journals.
    private static func save(_ controller: AttributesController) async throws -> UndoRecord {
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        controller.saveAttributes(nil)
        for _ in 0..<300 where records.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(records.count == 1)
        return try #require(records.first)
    }

    /// The song's tags as the core reads them.
    private static func tags(_ url: URL) throws -> MediaTags {
        try MediaDetails(source: FileByteSource(url: url)).tags
    }
}
