import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info's Image tab changing a photo (PLAN.md §M46 ▸ Slice 5, the app pass): the fields it offers,
/// when Save is live, Save writing the photo and the attributes as one undo, read back through ImageIO,
/// and what a failed save says. The pictures are ImageIO's own, the values made up, and the places
/// public landmarks.
@MainActor
@Suite("Get Info edits a photo")
struct PhotoMetadataEditingTests {
    // MARK: - The tab

    @Test("A JPEG's Image tab offers its words, date and place as fields; a GIF's keeps its rows")
    func offered() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpeg = folder.appending(path: "Harbour.jpg")
        try Self.photo(at: jpeg)
        let controller = try Self.controller(for: jpeg)
        let editor = try await Self.editor(of: controller)

        #expect(editor.titleField.stringValue == "Harbour at Dawn")
        #expect(PhotoMetadataEditor.tokens(of: editor.keywordsField) == ["harbour", "boats"])
        #expect(PhotoMetadataEditor.tokens(of: editor.creatorsField) == ["Old Artist"])
        #expect(editor.ratingStars.integerValue == 4 && editor.rejectedBox.state == .off)
        #expect(editor.dateBox.state == .on && editor.selectedOffset == 7200)
        #expect(editor.pickedDate() == PhotoDate(exif: "2021:06:01 10:20:30", offset: "+02:00"))
        #expect(editor.placeField.stringValue == "48.858222, 2.2945")
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)
        #expect(controller.mapsURL?.absoluteString.hasPrefix("maps://?ll=48.858222,2.2945") == true)

        let gif = folder.appending(path: "logo.gif")
        try Self.photo(.gif, at: gif)
        let other = try Self.controller(for: gif)
        for _ in 0..<300 where other.photoFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(other.photoFields != nil && other.photoEditor == nil)
    }

    @Test("Save goes live with an edit, and off while the place names none")
    func saveState() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpeg = folder.appending(path: "Harbour.jpg")
        try Self.photo(at: jpeg)
        let controller = try Self.controller(for: jpeg)
        let editor = try await Self.editor(of: controller)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        #expect(controller.saveButton?.isEnabled == true)

        Self.type("somewhere nice", into: editor.placeField, of: editor)
        #expect(!editor.isValid && controller.saveButton?.isEnabled == false)
        #expect(editor.placeNote.textColor == .systemOrange)
        #expect(controller.mapsURL == nil, "Show in Maps has no place to show")

        Self.type("-33.856784, 151.215297", into: editor.placeField, of: editor)
        #expect(editor.isValid && controller.saveButton?.isEnabled == true)
        #expect(
            editor.working.location?.altitude == nil,
            "the old altitude was measured at the old spot"
        )
        #expect(
            controller.mapsURL?.absoluteString.hasPrefix("maps://?ll=-33.856784,151.215297") == true
        )

        Self.type("Harbour at Dawn", into: editor.titleField, of: editor)
        Self.type("48.858222, 2.2945", into: editor.placeField, of: editor)
        #expect(editor.working.location?.altitude == 35, "the place as read, its altitude with it")
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)
    }

    // MARK: - Save

    @Test(
        "Save writes every field into the JPEG, ImageIO reads them back, and one undo takes them back"
    )
    func save() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpeg = folder.appending(path: "Harbour.jpg")
        try Self.photo(at: jpeg)
        let original = try Data(contentsOf: jpeg)
        let inode = try FileManager.default.attributesOfItem(atPath: jpeg.path)[.systemFileNumber] as? Int
        let controller = try Self.controller(for: jpeg, undoIn: folder)
        let editor = try await Self.editor(of: controller)

        Self.type("Opera House", into: editor.titleField, of: editor)
        editor.captionView.string = "Sails over the harbour."
        editor.captionView.didChangeText()
        Self.tokens(["harbour", "opera", "Ünïcode"], into: editor.keywordsField, of: editor)
        editor.ratingStars.integerValue = 5
        editor.ratingStars.sendAction(editor.ratingStars.action, to: editor.ratingStars.target)
        Self.tokens(["Ann Example", "Bob Example"], into: editor.creatorsField, of: editor)
        Self.type("© 2022 Example", into: editor.copyrightField, of: editor)
        let date = try #require(
            PhotoDate(year: 2022, month: 7, day: 8, hour: 9, minute: 10, second: 11, utcOffset: 7200)
        )
        editor.datePicker.dateValue = date.date
        editor.dateChanged(nil)
        let zone = try #require(
            editor.zonePopup.itemArray.first { $0.representedObject as? Int == 36000 }
        )
        editor.zonePopup.select(zone)
        editor.zoneChanged(nil)
        Self.type("33°51′24.4″ S, 151°12′55.1″ E", into: editor.placeField, of: editor)

        let record = try await Self.save(controller)
        #expect(record.label == .changeAttributes)
        guard case .restoreSavedFile = record.steps.last else {
            Issue.record("no photo step: \(record.steps)")
            return
        }
        let saved = try Self.details(jpeg)
        #expect(saved.title == "Opera House" && saved.caption == "Sails over the harbour.")
        #expect(saved.keywords == ["harbour", "opera", "Ünïcode"] && saved.rating == 5)
        #expect(saved.creators.joined(separator: "; ") == "Ann Example; Bob Example")
        #expect(saved.copyright == "© 2022 Example")
        #expect(
            saved.dateTaken == PhotoDate(
                year: 2022,
                month: 7,
                day: 8,
                hour: 9,
                minute: 10,
                second: 11,
                utcOffset: 36000
            ),
            "the clock kept, the zone moved"
        )
        let place = try #require(saved.location)
        #expect(abs(place.latitude + 33.856778) < 1e-5 && abs(place.longitude - 151.215306) < 1e-5)
        #expect(place.altitude == nil)
        #expect(saved.camera == "Example Camera X1", "what the camera measured stays")
        let after = try FileManager.default.attributesOfItem(atPath: jpeg.path)[.systemFileNumber] as? Int
        #expect(after == inode, "the same file")

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: jpeg) == original)
    }

    @Test(
        "A photo edit saved with a Modified date is one record, the photo's step last, and undoes and redoes whole"
    )
    func saveWithDate() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let jpeg = folder.appending(path: "Harbour.jpg")
        try Self.photo(at: jpeg)
        let original = try Data(contentsOf: jpeg)
        let stamp = try #require(FileStamp.current(ofFileAt: jpeg.path))
        let controller = try Self.controller(for: jpeg, undoIn: folder)
        let editor = try await Self.editor(of: controller)
        let date = Date(timeIntervalSince1970: 1_400_000_000.5)

        Self.type("A made-up title", into: editor.titleField, of: editor)
        controller.working.modificationDate = date
        let record = try await Self.save(controller)

        #expect(record.steps.count == 2)
        guard case .restoreAttributes = record.steps.first, case .restoreSavedFile = record.steps.last else {
            Issue.record("steps out of order: \(record.steps)")
            return
        }
        let kept = try FileAttributeIO.read(at: .local(jpeg.path)).attributes.modificationDate
        #expect(abs(kept.timeIntervalSince(date)) < 0.000_001, "the date the panel set wins")
        let edited = try Data(contentsOf: jpeg)

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: jpeg) == original)
        #expect(FileStamp.current(ofFileAt: jpeg.path) == stamp)

        var journal = UndoJournal()
        journal.record(record)
        _ = journal.takeForUndo()
        guard case let .fileOperation(redo)? = journal.redoTop else {
            Issue.record("nothing to redo")
            return
        }
        #expect(UndoJournal.revert(redo, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: jpeg) == edited)
        let redone = try FileAttributeIO.read(at: .local(jpeg.path)).attributes.modificationDate
        #expect(abs(redone.timeIntervalSince(date)) < 0.000_001)
    }

    @Test("A HEIC, a PNG and a TIFF ImageIO wrote take an edit, and read it back", arguments: [
        UTType.heic, .png, .tiff
    ])
    func otherFormats(_ type: UTType) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let photo = folder.appending(path: "Harbour")
            .appendingPathExtension(try #require(type.preferredFilenameExtension))
        try Self.photo(type, at: photo)
        let original = try Data(contentsOf: photo)
        let controller = try Self.controller(for: photo, undoIn: folder)
        let editor = try await Self.editor(of: controller)

        Self.type("Opera House", into: editor.titleField, of: editor)
        editor.dateBox.state = .off
        editor.dateBoxChanged(nil)
        Self.type("", into: editor.placeField, of: editor)
        let record = try await Self.save(controller)

        let saved = try Self.details(photo)
        #expect(saved.title == "Opera House")
        #expect(saved.dateTaken == nil && saved.location == nil, "taken away from every copy")
        #expect(saved.camera == "Example Camera X1")
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Self.details(photo).title == "Harbour at Dawn")
        #expect(try Data(contentsOf: photo) == original)
    }
}

/// The Image tab's words for a failed save and its zone pop-up (PLAN.md §M46 ▸ Slice 5).
@MainActor
@Suite("Get Info's photo editing words")
struct PhotoMetadataEditingWordsTests {
    @Test("Every way a photo save can fail has a sentence of its own")
    func sentences() {
        let failures: [PhotoMetadataSave.Failure] = [
            .changedSinceRead, .unreadable, .heldByAnotherApp, .notReadBack,
            .failed(.io(path: .local("/x"), code: EIO))
        ]
        let refusals: [PhotoEditRefusal] = [
            .unsupportedFormat, .damagedEXIF, .damagedXMP, .damagedIPTC, .tooLarge,
            .unsupportedLayout
        ]
        let sentences = failures.map { PhotoSaveText.sentence(for: $0, name: "photo.jpg") }
            + refusals.map { PhotoSaveText.sentence(for: .refused($0), name: "photo.jpg") }
        #expect(Set(sentences).count == sentences.count)
        #expect(sentences.allSatisfy { !$0.isEmpty })
    }

    @Test("The zone pop-up names each offset as the tab names a date's, the file's own among them")
    func zones() {
        var details = PhotoDetails()
        details.dateTaken = PhotoDate(
            year: 2020, month: 1, day: 2, hour: 3, minute: 4, second: 5, utcOffset: 1200
        )
        let editor = PhotoMetadataEditor(
            path: "/x.jpg", witness: nil, details: details, fallbackDate: .now
        )
        editor.fillZones(selecting: 1200)
        #expect(editor.selectedOffset == 1200, "an offset no zone keeps is offered too")
        let offsets = editor.zonePopup.itemArray.compactMap { $0.representedObject as? Int }
        #expect(offsets.contains(19800) && offsets.contains(-43200) && offsets.contains(50400))
        #expect(offsets == offsets.sorted())
        editor.fillZones(selecting: nil)
        #expect(editor.selectedOffset == nil && editor.zonePopup.indexOfSelectedItem == 0)
    }
}

// MARK: - Pictures

/// The pictures, the controller and the gestures the tests above share.
extension PhotoMetadataEditingTests {
    /// A folder of its own for one test; the caller removes it.
    static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "PhotoEdit-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// An 8 × 4 picture of `type` at `url`, with a camera, a date, a place and IPTC's words.
    static func photo(_ type: UTType = .jpeg, at url: URL) throws {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        )
        let properties: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: [
                kCGImagePropertyTIFFMake as String: "Example",
                kCGImagePropertyTIFFModel as String: "Example Camera X1",
                kCGImagePropertyTIFFArtist as String: "Old Artist"
            ],
            kCGImagePropertyExifDictionary as String: [
                kCGImagePropertyExifDateTimeOriginal as String: "2021:06:01 10:20:30",
                kCGImagePropertyExifDateTimeDigitized as String: "2021:06:01 10:20:30",
                kCGImagePropertyExifOffsetTimeOriginal as String: "+02:00"
            ],
            kCGImagePropertyGPSDictionary as String: [
                kCGImagePropertyGPSLatitude as String: 48.858222,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 2.2945,
                kCGImagePropertyGPSLongitudeRef as String: "E",
                kCGImagePropertyGPSAltitude as String: 35,
                kCGImagePropertyGPSAltitudeRef as String: 0
            ],
            kCGImagePropertyIPTCDictionary as String: [
                kCGImagePropertyIPTCObjectName as String: "Harbour at Dawn",
                kCGImagePropertyIPTCKeywords as String: ["harbour", "boats"],
                kCGImagePropertyIPTCStarRating as String: 4
            ]
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    static func controller(for url: URL, undoIn folder: URL? = nil) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        let controller = try AttributesController(snapshot: AttributesSnapshot.read(entry))
        if let folder {
            let store = ArchiveUndoStore(root: folder.appending(path: "undo"))
            controller.metadataUndoCopy = { ComparedFileSave.UndoCopy(store: store, live: []) }
        }
        _ = controller.view
        return controller
    }

    /// The Image tab's editor, once the photo has been read off the main thread.
    static func editor(of controller: AttributesController) async throws -> PhotoMetadataEditor {
        for _ in 0..<300 where controller.photoEditor == nil && controller.photoFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.photoEditor)
    }

    static func type(_ text: String, into field: NSTextField, of editor: PhotoMetadataEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    static func tokens(
        _ tokens: [String],
        into field: NSTokenField,
        of editor: PhotoMetadataEditor
    ) {
        field.objectValue = tokens
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    /// Saves, and waits for the record the Save journals.
    static func save(_ controller: AttributesController) async throws -> UndoRecord {
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        controller.saveAttributes(nil)
        for _ in 0..<300 where records.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(records.count == 1)
        return try #require(records.first)
    }

    static func details(_ url: URL) throws -> PhotoDetails {
        try #require(PhotoRead.details(at: url))
    }
}
