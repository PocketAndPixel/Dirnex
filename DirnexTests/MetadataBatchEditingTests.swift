import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info's Image and Audio tabs for several items (PLAN.md §M46 ▸ Slice 8, the app pass): which tab
/// is offered for which part of the selection, the shift and the earliest photo's new date moving
/// together, the place, and when Save is live. The songs and Save are in `MetadataBatchSaveTests`. The
/// pictures are ImageIO's own, the songs the core's fixtures, and the values made up.
@MainActor
@Suite("Get Info offers the Image and Audio tabs for several items")
struct MetadataBatchEditingTests {
    // MARK: - The tabs

    @Test(
        "Each tab is offered for the part of the selection it can change, and says how much that is"
    )
    func offered() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)

        #expect(
            controller.photoCandidates.map(\.name) == ["Harbour.jpg", "Bridge.jpg", "undated.jpg"]
        )
        #expect(controller.songCandidates.map(\.name) == ["song.flac", "song.mp3"])
        #expect(controller.editablePhotos.count == 3 && controller.editableSongs.count == 2)
        let photos = try #require(controller.photoEditor).summary
        #expect(photos.count == 3 && photos.undated == 1 && photos.placed == 1)

        let image = MetadataBatchSheet.texts(in: try MetadataBatchSheet.tab(2, of: controller))
        #expect(image.contains(MetadataBatchText.changes(3, of: 6)))
        #expect(image.contains(MetadataBatchText.undated(1)))
        #expect(image.contains(MetadataBatchText.placed(1)))
        let audio = MetadataBatchSheet.texts(in: try MetadataBatchSheet.tab(3, of: controller))
        #expect(audio.contains(MetadataBatchText.changes(2, of: 6)))
        #expect(controller.metadataPlan() == nil && controller.saveButton?.isEnabled == false)

        // A selection of photos alone has no note to make, and no Audio tab.
        let alone = try MetadataBatchSheet.controller(folder, ["Harbour.jpg", "Bridge.jpg"])
        try await MetadataBatchSheet.read(alone, songs: false)
        #expect(try MetadataBatchSheet.tabView(of: alone).numberOfTabViewItems == 3)
        #expect(
            !MetadataBatchSheet.texts(in: try MetadataBatchSheet.tab(2, of: alone)).contains(
                MetadataBatchText.changes(2, of: 2)
            )
        )

        // Nothing to edit, nothing offered.
        let text = try MetadataBatchSheet.controller(folder, ["notes.txt"])
        #expect(text.photoCandidates.isEmpty && text.songCandidates.isEmpty)
        #expect(try MetadataBatchSheet.tabView(of: text).numberOfTabViewItems == 2)
    }

    // MARK: - Photos

    @Test("The shift and the earliest photo's new date are one value: either moves the other")
    func linked() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.photoEditor)
        let earliest = try #require(PhotoDate(exif: "2021:06:01 10:20:30", offset: "+02:00"))
        #expect(editor.earliestPicker.dateValue == PhotoBatchEditor.clock(of: earliest))

        MetadataBatchSheet.type("1", into: editor.dayField, of: editor)
        MetadataBatchSheet.type("2", into: editor.hourField, of: editor)
        #expect(editor.shift == 93600)
        let later = try #require(PhotoDate(exif: "2021:06:02 12:20:30"))
        #expect(editor.earliestPicker.dateValue == PhotoBatchEditor.clock(of: later))

        let earlier = try #require(PhotoDate(exif: "2021:06:01 09:50:30"))
        editor.earliestPicker.dateValue = try #require(PhotoBatchEditor.clock(of: earlier))
        editor.pickerChanged(nil)
        #expect(editor.directionPopup.indexOfSelectedItem == 1, "earlier")
        let fields = [editor.dayField, editor.hourField, editor.minuteField, editor.secondField]
        #expect(fields.map(\.stringValue) == ["0", "0", "30", "0"])
        #expect(editor.edit.shift == -1800 && editor.edit.zone == .leave)

        // A zone keeps each photo's clock, so it leaves the picker where it is.
        let shown = editor.earliestPicker.dateValue
        let plusOne = try #require(
            editor.zonePopup.itemArray.firstIndex { $0.representedObject as? Int == 3600 }
        )
        editor.zonePopup.selectItem(at: plusOne)
        editor.shiftChanged(nil)
        #expect(editor.earliestPicker.dateValue == shown)
        #expect(editor.edit == PhotoBatchEdit(shift: -1800, zone: .set(3600)))
        #expect(controller.metadataPlan()?.photo == editor.edit)
    }

    @Test(
        "Save is live with a shift the photos can take, and off for words or a shift past the calendar"
    )
    func photoSaveState() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.photoEditor)

        MetadataBatchSheet.type("1", into: editor.dayField, of: editor)
        #expect(controller.saveButton?.isEnabled == true)
        #expect(
            controller.metadataPlan()?.files.map(\.name) == [
                "Harbour.jpg",
                "Bridge.jpg",
                "undated.jpg"
            ]
        )

        MetadataBatchSheet.type("one", into: editor.dayField, of: editor)
        #expect(!editor.isValid && controller.saveButton?.isEnabled == false)
        #expect(editor.shiftNote.stringValue == MetadataBatchText.wholeNumbers)
        #expect(controller.metadataPlan() == nil)

        editor.directionPopup.selectItem(at: 1)
        MetadataBatchSheet.type("740000", into: editor.dayField, of: editor)
        #expect(editor.shiftNote.stringValue == MetadataBatchText.outOfRange(name: "Harbour.jpg"))
        #expect(controller.saveButton?.isEnabled == false)

        MetadataBatchSheet.type("0", into: editor.dayField, of: editor)
        #expect(
            editor.isValid && controller.metadataPlan() == nil,
            "a shift of nothing changes nothing"
        )
        #expect(controller.saveButton?.isEnabled == false)
    }

    @Test("The place is kept, set to the field's coordinates, or taken from every photo")
    func place() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        let editor = try #require(controller.photoEditor)
        #expect(!editor.placeField.isEnabled && editor.edit.place == .leave)

        editor.placePopup.selectItem(at: 1)
        editor.placeChanged(nil)
        #expect(editor.placeField.isEnabled && !editor.isValid)
        #expect(controller.saveButton?.isEnabled == false, "Set to names no place yet")

        MetadataBatchSheet.type("-33.856784, 151.215297", into: editor.placeField, of: editor)
        let location = try #require(PhotoLocation(coordinates: "-33.856784, 151.215297"))
        #expect(editor.edit.place == .set(location) && controller.saveButton?.isEnabled == true)

        editor.placePopup.selectItem(at: 2)
        editor.placeChanged(nil)
        #expect(!editor.placeField.isEnabled && editor.edit.place == .remove)
        #expect(controller.saveButton?.isEnabled == true)
    }
}

/// The selection, the sheet and the gestures the Image and Audio tabs' tests share.
@MainActor
enum MetadataBatchSheet {
    /// The order the tests mark the folder's files in: photos and songs mixed, and a text file.
    static let marked = [
        "Harbour.jpg",
        "song.flac",
        "Bridge.jpg",
        "notes.txt",
        "undated.jpg",
        "song.mp3"
    ]

    static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

    static let small = FileEntry(
        path: .local("/test/a.flac"), name: "a.flac", kind: .file,
        byteSize: 1000, modificationDate: .now, creationDate: .now,
        isHidden: false, permissions: 0o644, inode: 0
    )

    /// A folder of its own holding two dated photos (one with a place), an undated one, two songs and a
    /// text file; the caller removes the folder.
    static func selection() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "MetadataBatch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try photo(
            at: folder.appending(path: "Harbour.jpg"),
            taken: "2021:06:01 10:20:30",
            placed: true
        )
        try photo(at: folder.appending(path: "Bridge.jpg"), taken: "2021:06:03 08:00:00")
        try photo(at: folder.appending(path: "undated.jpg"), taken: nil)
        for (fixture, name) in [
            ("Sound/lavf-tagged.flac", "song.flac"),
            ("Sound/lame-vbr.mp3", "song.mp3")
        ] {
            try FileManager.default.copyItem(
                at: fixtures.appending(path: fixture),
                to: folder.appending(path: name)
            )
        }
        try Data("not a photo".utf8).write(to: folder.appending(path: "notes.txt"))
        return folder
    }

    /// An 8 × 4 JPEG, taken at `taken` in +02:00, at the Eiffel Tower where `placed`.
    static func photo(at url: URL, taken: String?, placed: Bool = false) throws {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.8, green: 0.4, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        )
        var properties: [String: Any] = [:]
        if let taken {
            properties[kCGImagePropertyExifDictionary as String] = [
                kCGImagePropertyExifDateTimeOriginal as String: taken,
                kCGImagePropertyExifOffsetTimeOriginal as String: "+02:00"
            ]
        }
        if placed {
            properties[kCGImagePropertyGPSDictionary as String] = [
                kCGImagePropertyGPSLatitude as String: 48.8582,
                kCGImagePropertyGPSLatitudeRef as String: "N",
                kCGImagePropertyGPSLongitude as String: 2.2945,
                kCGImagePropertyGPSLongitudeRef as String: "E"
            ]
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// The loaded sheet over `names` in `folder`, in that order.
    static func controller(_ folder: URL, _ names: [String]) throws -> MultiAttributesController {
        let items = try names.map { name in
            let entry = try LocalBackend().stat(at: .local(folder.appending(path: name).path))
            let reading = try FileAttributeIO.read(at: entry.path)
            return MultiAttributesController.Item(
                entry: entry,
                attributes: reading.attributes,
                isSymlink: reading.isSymlink,
                hasAccessControlList: false
            )
        }
        let controller = MultiAttributesController(items: items)
        _ = controller.view
        return controller
    }

    /// Waits for the tabs to read their files off the main thread.
    static func read(_ controller: MultiAttributesController, songs: Bool = true) async throws {
        for _ in 0..<500 where controller.photoEditor == nil || (
            songs && controller.soundEditor == nil
        ) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.photoEditor != nil)
        if songs { try #require(controller.soundEditor != nil) }
    }

    static func tabView(of controller: MultiAttributesController) throws -> NSTabView {
        try #require(views(in: controller.view).compactMap { $0 as? NSTabView }.first)
    }

    /// The tab at `index`: General, Permissions, then Image and Audio where both are offered.
    static func tab(_ index: Int, of controller: MultiAttributesController) throws -> NSView {
        try #require(tabView(of: controller).tabViewItem(at: index).view)
    }

    static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views(in:))
    }

    static func texts(in view: NSView) -> [String] {
        views(in: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }

    static func type(_ text: String, into field: NSTextField, of editor: PhotoBatchEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }

    static func type(_ text: String, into field: NSTextField, of editor: SoundBatchEditor) {
        field.stringValue = text
        editor.controlTextDidChange(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
    }
}
