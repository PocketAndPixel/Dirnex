import AppKit
import DirnexCore
import Foundation
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info's Audio tab changing a song's cover (PLAN.md §M46 ▸ Slice 10, the app pass): the square and its
/// buttons, what a drop or a paste offers, the picture taken or refused, and Save writing it with the tags
/// as one undo, read back through the core. The songs are the core's fixtures, copied, and the pictures
/// made here.
@MainActor
@Suite("Get Info changes a song's cover")
struct SoundCoverEditingTests {
    private typealias Songs = SoundMetadataEditingTests

    // MARK: - The tab

    @Test("A song's cover shows with its buttons; a song with none says so; a WMA keeps its rows")
    func offered() async throws {
        let (folder, flac) = try Songs.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Songs.controller(for: flac)
        let editor = try await Songs.editor(of: controller)
        let cover = try #require(controller.soundCover)
        #expect(editor.cover === cover && cover.edit == nil)
        #expect(cover.well.image?.size == NSSize(width: 16, height: 16), "the FLAC's own PNG")
        #expect(cover.removeButton.isEnabled && cover.well.canRemove)
        #expect(
            cover.note.stringValue == SoundCoverText.hint && cover.note.textColor == .secondaryLabelColor
        )
        #expect(
            cover.folder?.lastPathComponent == folder.lastPathComponent,
            "Choose opens beside the song"
        )
        #expect(cover.afterRemoval == nil, "its only picture")
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)

        let (bare, mp3) = try Songs.copy("Sound/lavf-cbr.mp3", as: "song.mp3")
        defer { try? FileManager.default.removeItem(at: bare) }
        let none = try Songs.controller(for: mp3)
        _ = try await Songs.editor(of: none)
        let empty = try #require(none.soundCover)
        #expect(empty.well.image == nil && empty.well.placeholder == SoundCoverText.noCover)
        #expect(!empty.removeButton.isEnabled && !empty.well.canRemove)

        let (asf, wma) = try Songs.copy("ASF/lavf-wmav2.wma", as: "song.wma")
        defer { try? FileManager.default.removeItem(at: asf) }
        let other = try Songs.controller(for: wma)
        for _ in 0..<300 where other.soundFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(other.soundFields != nil && other.soundCover == nil)
    }

    @Test(
        "After Remove the square shows the picture the song will show: the next front cover, else the first"
    )
    func afterRemoval() {
        func picture(_ type: Int?, at start: UInt64) -> MediaPicture {
            MediaPicture(type: type, mimeType: "image/jpeg", location: start..<start + 10)
        }
        var tags = MediaTags()
        tags.pictures = [
            picture(4, at: 0),
            picture(3, at: 10),
            picture(0, at: 20),
            picture(3, at: 30)
        ]
        #expect(SoundDetailsText.coverAfterRemoval(tags) == picture(3, at: 30))
        tags.pictures = [picture(4, at: 0), picture(3, at: 10), picture(0, at: 20)]
        #expect(SoundDetailsText.coverAfterRemoval(tags) == picture(4, at: 0))
        tags.pictures = [picture(nil, at: 0), picture(nil, at: 10)]
        #expect(SoundDetailsText.coverAfterRemoval(tags) == picture(nil, at: 10), "an M4A's second")
        tags.pictures = [picture(3, at: 0)]
        #expect(SoundDetailsText.coverAfterRemoval(tags) == nil)
        tags.pictures = []
        #expect(SoundDetailsText.coverAfterRemoval(tags) == nil)
    }

    @Test(
        "A drop or a paste offers the first file, else a PNG's, a JPEG's or a TIFF's bytes, else nothing"
    )
    func offers() throws {
        let board = NSPasteboard(
            name: NSPasteboard.Name("SoundCoverEditingTests-\(UUID().uuidString)")
        )
        defer { board.releaseGlobally() }
        let front = URL(fileURLWithPath: "/private/tmp/front.jpg")
        board.clearContents()
        board.writeObjects([front as NSURL, URL(fileURLWithPath: "/private/tmp/back.jpg") as NSURL])
        #expect(SoundCoverWell.offer(from: board) == .file(front))

        // What a pane's ⌘C puts on the board for a file on this disk: its payload and its URL.
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "SoundCover-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "front.png")
        try Self.picture(.png, at: file)
        let entry = try LocalBackend().stat(at: .local(file.path))
        board.clearContents()
        board.writeObjects(PanelPasteboard.items(for: [entry]))
        #expect(SoundCoverWell.offer(from: board) == .file(file))

        let bytes = Data([1, 2, 3])
        for type in [NSPasteboard.PasteboardType.png, SoundCoverWell.jpegType, .tiff] {
            board.clearContents()
            board.setData(bytes, forType: type)
            #expect(SoundCoverWell.offer(from: board) == .data(bytes), "\(type.rawValue)")
        }
        board.clearContents()
        board.setString("front.jpg", forType: .string)
        #expect(SoundCoverWell.offer(from: board) == nil)
        // A server row's ⌘C carries the payload alone, with no file to read.
        board.clearContents()
        board.setData(Data("{}".utf8), forType: PanelPasteboard.locationsType)
        #expect(SoundCoverWell.offer(from: board) == nil)
        #expect(!SoundCoverWell(side: 64, label: "").take(from: board))
    }

    @Test(
        "A picture dropped shows and lights Save; one that is not a picture is named; Remove takes the song's"
    )
    func taking() async throws {
        let (folder, flac) = try Songs.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Songs.controller(for: flac)
        let editor = try await Songs.editor(of: controller)
        let cover = try #require(controller.soundCover)
        let front = folder.appending(path: "front.jpg")
        try Self.picture(.jpeg, at: front)
        let jpeg = try SoundCover.taking(fileAt: front.path).get()

        let board = NSPasteboard(
            name: NSPasteboard.Name("SoundCoverEditingTests-\(UUID().uuidString)")
        )
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([front as NSURL])
        #expect(cover.well.take(from: board))
        try await Self.until { cover.edit != nil }
        #expect(cover.edit == .set(jpeg) && cover.well.image?.size == NSSize(width: 8, height: 4))
        #expect(editor.hasChanges && controller.saveButton?.isEnabled == true)
        #expect(cover.removeButton.isEnabled)

        let notes = folder.appending(path: "notes.txt")
        try Data("not a picture".utf8).write(to: notes)
        cover.take(.file(notes))
        try await Self.until { cover.note.textColor == .systemOrange }
        #expect(cover.note.stringValue == SoundCoverText.refusal(.notPicture))
        #expect(cover.edit == .set(jpeg), "the picture taken before stays")

        cover.removeButton.performClick(nil)
        #expect(cover.edit == .remove && cover.well.image == nil)
        #expect(cover.well.placeholder == SoundCoverText.noCover && !cover.removeButton.isEnabled)
        #expect(
            cover.note.stringValue == SoundCoverText.hint && cover.note.textColor == .secondaryLabelColor
        )
        #expect(controller.saveButton?.isEnabled == true)

        // Delete in the square does what Remove Cover does.
        let other = try Songs.controller(for: flac)
        _ = try await Songs.editor(of: other)
        let square = try #require(other.soundCover)
        square.well.keyDown(with: try Self.key("\u{7F}"))
        #expect(square.edit == .remove)
    }

    @Test("A picture taken into a song with no cover, then Remove, leaves nothing to save")
    func removeTaken() async throws {
        let (folder, mp3) = try Songs.copy("Sound/lavf-cbr.mp3", as: "song.mp3")
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try Songs.controller(for: mp3)
        let editor = try await Songs.editor(of: controller)
        let cover = try #require(controller.soundCover)
        let front = folder.appending(path: "front.png")
        try Self.picture(.png, at: front)
        var asked = 0
        cover.askForFile = { answer in
            asked += 1
            answer(front)
        }
        cover.chooseButton.performClick(nil)
        try await Self.until { cover.edit != nil }
        #expect(asked == 1 && controller.saveButton?.isEnabled == true)
        cover.removeButton.performClick(nil)
        #expect(cover.edit == nil && cover.well.image == nil && !cover.removeButton.isEnabled)
        #expect(!editor.hasChanges && controller.saveButton?.isEnabled == false)
    }

    // MARK: - Save

    @Test(
        "Save writes a FLAC's new cover with its title as one record, read first, and undo puts it back"
    )
    func saveFLAC() async throws {
        let (folder, flac) = try Songs.copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: flac)
        let controller = try Songs.controller(for: flac, undoIn: folder)
        let editor = try await Songs.editor(of: controller)
        let cover = try #require(controller.soundCover)
        let front = folder.appending(path: "front.jpg")
        try Self.picture(.jpeg, at: front)
        cover.take(.file(front))
        try await Self.until { cover.edit != nil }
        Songs.type("A made-up title", into: editor.titleField, of: editor)
        let record = try await Songs.save(controller)

        #expect(record.steps.count == 1)
        let tags = try Songs.tags(flac)
        #expect(tags.title == "A made-up title" && tags.artist == "The Example Ensemble")
        let written = try #require(tags.pictures.first)
        #expect(tags.pictures.count == 1 && written.type == MediaPicture.frontCover)
        #expect(written.mimeType == "image/jpeg" && written.width == 8 && written.height == 4)
        #expect(try written.data(from: FileByteSource(url: flac)) == Data(contentsOf: front))

        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(try Data(contentsOf: flac) == original)
    }

    @Test(
        "Remove Cover takes an M4A's picture away, and a song with none takes one, each undone",
        arguments: [
            ("Sound/lavf-tagged.m4a", "song.m4a", false),
            ("Sound/lavf-cbr.mp3", "song.mp3", true)
        ]
    )
    func saveCoverAlone(fixture: String, name: String, adds: Bool) async throws {
        let (folder, song) = try Songs.copy(fixture, as: name)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try Data(contentsOf: song)
        let controller = try Songs.controller(for: song, undoIn: folder)
        let editor = try await Songs.editor(of: controller)
        let cover = try #require(controller.soundCover)
        let front = folder.appending(path: "front.png")
        try Self.picture(.png, at: front)
        if adds {
            cover.take(.file(front))
            try await Self.until { cover.edit != nil }
        } else {
            cover.removeButton.performClick(nil)
        }
        #expect(editor.hasChanges && controller.saveButton?.isEnabled == true, "\(name)")
        let record = try await Songs.save(controller)

        let pictures = try Songs.tags(song).pictures
        if adds {
            #expect(pictures.count == 1 && pictures.first?.mimeType == "image/png")
            #expect(
                try pictures.first?.data(from: FileByteSource(url: song)) == Data(contentsOf: front)
            )
        } else {
            #expect(pictures.isEmpty, "\(name)")
        }
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded, "\(name)")
        #expect(try Data(contentsOf: song) == original, "\(name)")
    }

    // MARK: - Helpers

    /// An 8 × 4 picture in `type` at `url`.
    static func picture(_ type: UTType, at url: URL) throws {
        let context = try #require(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }

    /// Waits for `condition`, which a read off the main thread settles.
    static func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(condition())
    }

    private static func key(_ characters: String) throws -> NSEvent {
        try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: 51
        ))
    }
}
