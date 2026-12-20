import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info and a TIFF of several pages (PLAN.md §M46 ▸ Slice 11, the app pass; Oleg, 2026-12-19): an edit
/// goes into every page, the tab says so, and Save asks before it replaces what a later page says and the
/// first does not. The sheets are real ones on windows never shown. The pictures are ImageIO's own.
@MainActor
@Suite("Get Info edits every page of a TIFF")
struct PhotoPagesEditingTests {
    private typealias Photo = PhotoMetadataEditingTests

    /// What one page says.
    private struct Page {
        var caption: String?
        var copyright: String?
        var taken: String?
    }

    /// Pictures of `type` in one file at `url`, 8 × 4 each, an animation's frames for a PNG.
    private static func write(_ pages: [Page], _ type: UTType = .tiff, at url: URL) throws {
        let destination = try #require(
            CGImageDestinationCreateWithURL(
                url as CFURL,
                type.identifier as CFString,
                pages.count,
                nil
            )
        )
        for (index, page) in pages.enumerated() {
            let context = try #require(CGContext(
                data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ))
            context.setFillColor(red: CGFloat(index) / 4, green: 0.4, blue: 0.8, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
            var tiff: [String: Any] = [:]
            tiff[kCGImagePropertyTIFFImageDescription as String] = page.caption
            tiff[kCGImagePropertyTIFFCopyright as String] = page.copyright
            var properties: [String: Any] = [kCGImagePropertyTIFFDictionary as String: tiff]
            if let taken = page.taken {
                properties[kCGImagePropertyExifDictionary as String] = [
                    kCGImagePropertyExifDateTimeOriginal as String: taken
                ]
            }
            CGImageDestinationAddImage(
                destination, try #require(context.makeImage()), properties as CFDictionary
            )
        }
        #expect(CGImageDestinationFinalize(destination))
    }

    /// The Image tab's sheet for `url` on a window of its own, never shown, once the photo is read.
    private static func sheet(
        for url: URL, undoIn folder: URL
    ) async throws -> (controller: AttributesController, window: NSWindow) {
        let controller = try Photo.controller(for: url, undoIn: folder)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        _ = try await Photo.editor(of: controller)
        return (controller, window)
    }

    /// The question over `window`, once it is up.
    private static func question(over window: NSWindow) async throws -> (
        text: [String],
        buttons: [NSButton]
    ) {
        try await settleUntil { window.attachedSheet != nil }
        let views = try MetadataBatchSheet.views(in: #require(window.attachedSheet?.contentView))
        return (
            views.compactMap { ($0 as? NSTextField)?.stringValue },
            views.compactMap { $0 as? NSButton }
        )
    }

    private static func press(_ title: String, in buttons: [NSButton]) throws {
        try #require(buttons.first { $0.title == title }).performClick(nil)
    }

    private static let cancel = String(localized: "Cancel", comment: "Button that discards an edit.")

    // MARK: - One photo

    @Test(
        "The tab counts a TIFF's pages above the fields, and says nothing of an animation's frames"
    )
    func note() async throws {
        let folder = try Photo.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appending(path: "scan.tif")
        try Self.write([Page(caption: "One"), Page(caption: "Two"), Page()], at: scan)
        let single = folder.appending(path: "single.tif")
        try Self.write([Page(caption: "One")], at: single)
        let frames = folder.appending(path: "frames.png")
        try Self.write([Page(), Page()], .png, at: frames)

        #expect(try Photo.details(scan).laterPages.map(\.caption) == ["Two", nil])
        #expect(
            try Photo.details(frames).imageCount == 2 && Photo.details(frames).laterPages.isEmpty
        )
        for (url, pages) in [(scan, 3), (single, nil), (frames, nil)] {
            let controller = try Photo.controller(for: url)
            let editor = try await Photo.editor(of: controller)
            #expect(editor.captionView.string == (url == frames ? "" : "One"))
            // The Image tab, the last, whether it is showing or not.
            let tabs = MetadataBatchSheet.views(in: controller.view).compactMap { $0 as? NSTabView }
            let pane = try #require(tabs.first?.tabViewItems.last?.view)
            let texts = MetadataBatchSheet.texts(in: pane)
            #expect(texts.contains(PhotoDetailsText.captionLabel), "the pane with the fields")
            #expect(
                texts.contains(PhotoPagesQuestion.note(pages: 3)) == (pages == 3),
                "\(url.lastPathComponent)"
            )
        }
    }

    @Test(
        "Save asks before it replaces a later page's own words; Cancel writes nothing, yes writes every page"
    )
    func asks() async throws {
        let folder = try Photo.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appending(path: "scan.tif")
        try Self.write(
            [Page(caption: "One"), Page(caption: "Two", copyright: "Ann Example"), Page()], at: scan
        )
        let original = try Data(contentsOf: scan)
        let (controller, window) = try await Self.sheet(for: scan, undoIn: folder)
        defer { window.close() }
        let editor = try #require(controller.photoEditor)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        editor.captionView.string = "Every page"
        editor.captionView.didChangeText()

        controller.saveAttributes(nil)
        var asked = try await Self.question(over: window)
        #expect(asked.text.contains(PhotoPagesQuestion.title(name: "scan.tif")))
        #expect(
            asked.text.contains(PhotoPagesQuestion.detail(pages: 1)),
            "the second page alone loses something"
        )
        try Self.press(Self.cancel, in: asked.buttons)
        try await settleUntil { window.attachedSheet == nil }
        #expect(try Data(contentsOf: scan) == original && records.isEmpty)
        #expect(
            controller.saveButton?.isEnabled == true && editor.hasChanges,
            "the edit is still there"
        )

        controller.saveAttributes(nil)
        asked = try await Self.question(over: window)
        try Self.press(PhotoPagesQuestion.change, in: asked.buttons)
        try await settleUntil { !records.isEmpty }
        let saved = try Photo.details(scan)
        #expect(
            ([saved] + saved.laterPages).map(\.caption) == Array(repeating: "Every page", count: 3)
        )
        #expect(
            saved.laterPages.map(\.copyright) == ["Ann Example", nil],
            "a field nobody changed stays"
        )
        #expect(UndoJournal.revert(try #require(records.first), using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: scan) == original)
    }

    @Test("Save asks nothing where the later pages agree with the first or say nothing")
    func doesNotAsk() async throws {
        let folder = try Photo.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let scan = folder.appending(path: "scan.tif")
        try Self.write(
            [Page(caption: "One"), Page(caption: "One", copyright: "Ann Example"), Page()], at: scan
        )
        let (controller, window) = try await Self.sheet(for: scan, undoIn: folder)
        defer { window.close() }
        let editor = try #require(controller.photoEditor)
        var records: [UndoRecord] = []
        controller.recordUndo = { records.append($0) }
        editor.captionView.string = "Every page"
        editor.captionView.didChangeText()
        controller.saveAttributes(nil)
        #expect(window.attachedSheet == nil)
        try await settleUntil { !records.isEmpty }
        let saved = try Photo.details(scan)
        #expect(
            ([saved] + saved.laterPages).map(\.caption) == Array(repeating: "Every page", count: 3)
        )
    }

    // MARK: - Several photos

    /// A PNG and two TIFFs taken one day, the second page of `scan.tif` on another.
    private static func selection() throws -> URL {
        let folder = try Photo.folder()
        try write([Page(taken: "2021:06:01 10:20:30")], .png, at: folder.appending(path: "shot.png"))
        try write(
            [Page(taken: "2021:06:01 11:00:00"), Page(taken: "1999:01:02 03:04:05")],
            at: folder.appending(path: "scan.tif")
        )
        try write(
            [Page(taken: "2021:06:01 12:00:00"), Page()], at: folder.appending(path: "plain.tiff")
        )
        return folder
    }

    private static let names = ["shot.png", "scan.tif", "plain.tiff"]

    @Test(
        "PNGs and TIFFs are in the batch, and their dates move, every page of a TIFF with the first"
    )
    func batch() async throws {
        let folder = try Self.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, Self.names)
        try await MetadataBatchSheet.read(controller, songs: false)
        #expect(controller.editablePhotos.map(\.entry.name) == Self.names)
        let editor = try #require(controller.photoEditor)
        MetadataBatchSheet.type("1", into: editor.dayField, of: editor)
        let plan = try #require(controller.metadataPlan())
        #expect(plan.files.map(\.name) == Self.names)
        #expect(plan.photosLosingPages == 1, "the one whose second page was taken another day")

        let store = ArchiveUndoStore(root: folder.appending(path: "undo"))
        let outcome = MetadataBatch.run(
            plan.job(modified: nil), files: plan.files,
            photoReader: { PhotoRead.details(at: URL(fileURLWithPath: $0)) },
            undoCopy: { ComparedFileSave.UndoCopy(store: store, live: []) }
        )
        #expect(outcome.changed.map(\.lastComponent) == Self.names && outcome.failures.isEmpty)
        let dates = try Self.names.map { name in
            let details = try Photo.details(folder.appending(path: name))
            return ([details] + details.laterPages).map(\.dateTaken)
        }
        #expect(dates == [
            [PhotoDate(exif: "2021:06:02 10:20:30")],
            Array(repeating: PhotoDate(exif: "2021:06:02 11:00:00"), count: 2),
            Array(repeating: PhotoDate(exif: "2021:06:02 12:00:00"), count: 2)
        ])
    }

    @Test("The batch is queued only once the question about later pages is answered")
    func batchAsks() async throws {
        let folder = try Self.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, Self.names)
        let window = NSWindow(contentViewController: controller)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        try await MetadataBatchSheet.read(controller, songs: false)
        let editor = try #require(controller.photoEditor)
        MetadataBatchSheet.type("1", into: editor.dayField, of: editor)
        var queued: [[String]] = []
        controller.enqueueMetadataBatch = { queued.append($1.map(\.name)) }

        controller.saveAttributes(nil)
        var asked = try await Self.question(over: window)
        #expect(asked.text.contains(PhotoPagesQuestion.batchTitle))
        #expect(asked.text.contains(PhotoPagesQuestion.batchDetail(photos: 1)))
        try Self.press(Self.cancel, in: asked.buttons)
        try await settleUntil { window.attachedSheet == nil }
        #expect(queued.isEmpty && controller.metadataPlan() != nil)

        controller.saveAttributes(nil)
        asked = try await Self.question(over: window)
        try Self.press(PhotoPagesQuestion.change, in: asked.buttons)
        try await settleUntil { !queued.isEmpty }
        #expect(queued == [Self.names])
    }
}
