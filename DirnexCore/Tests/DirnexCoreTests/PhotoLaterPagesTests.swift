import Foundation
import Testing

@testable import DirnexCore

/// A TIFF's later pages (PLAN.md §M46 ▸ Slice 11; Oleg, 2026-12-19): an edit goes into every page, the
/// save reads each one back, and the app can say beforehand how many would lose words of their own.
@Suite("Photo later pages")
struct PhotoLaterPagesTests {
    private typealias Writer = PhotoTestWriter

    private static func page(_ caption: String?, _ copyright: String? = nil) -> PhotoDetails {
        var details = PhotoDetails()
        details.caption = caption
        details.copyright = copyright
        return details
    }

    private static func first(_ caption: String?, later: [PhotoDetails]) -> PhotoDetails {
        var details = page(caption)
        details.laterPages = later
        return details
    }

    @Test("A page is written over where it says something of its own in a field the edit changes")
    func overwritten() {
        let original = Self.first("One", later: [
            Self.page("One"), Self.page("Two"), Self.page(nil), Self.page("New"),
            Self.page("Two", "Ann")
        ])
        var edited = PhotoMetadata(original)
        #expect(original.pagesOverwritten(by: edited) == 0, "nothing changes")
        edited.copyright = "Someone"
        #expect(original.pagesOverwritten(by: edited) == 1, "the one page with a copyright")
        edited = PhotoMetadata(original)
        edited.caption = "New"
        // The two that say "Two"; not the one that says what the first does, nor the empty one, nor the one
        // that says the new caption already.
        #expect(original.pagesOverwritten(by: edited) == 2)
        edited.caption = nil
        #expect(
            original.pagesOverwritten(by: edited) == 3,
            "clearing takes the new caption's as well"
        )
        let saved = Self.first("New", later: [Self.page("New", "Ann"), Self.page("New")])
        edited.caption = "Newer"
        #expect(
            saved.pagesOverwritten(by: edited) == 0,
            "pages an edit made agree lose nothing unseen"
        )
        #expect(Self.page("One").pagesOverwritten(by: edited) == 0, "a file of one page has none")
    }

    @Test("Each page reads back with the edited fields and the rest of its own")
    func readsAsEdited() {
        let original = Self.first("One", later: [Self.page("Two", "Ann")])
        var edited = PhotoMetadata(original)
        edited.caption = "New"
        func read(_ later: PhotoDetails) -> Bool {
            PhotoMetadataWrite.readsAsEdited(
                Self.first("New", later: [later]), edited: edited, original: original
            )
        }
        #expect(read(Self.page("New", "Ann")))
        #expect(!read(Self.page("Two", "Ann")), "the edit did not land")
        #expect(!read(Self.page("New")), "its copyright is gone")
        var turned = Self.page("New", "Ann")
        turned.orientation = 6
        #expect(!read(turned))
        #expect(
            !PhotoMetadataWrite.readsAsEdited(
                Self.first("New", later: []),
                edited: edited,
                original: original
            ),
            "a page is gone"
        )
    }

    // MARK: - Saving

    /// Reads a TIFF's captions and dates from its pages, in ImageIO's place.
    private static func reader(_ path: String) -> PhotoDetails? {
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? TIFFMetadataFile([UInt8](data))
        else { return nil }
        let pages = file.pages.compactMap { offset -> PhotoDetails? in
            guard let block = try? EXIFBlock(page: offset, of: file.bytes) else { return nil }
            var details = PhotoDetails()
            details.caption = block.text(PhotoEXIFEdit.Tag.imageDescription, in: .primary)
                ?? block.entry(TIFFMetadataFile.Tag.xmp, in: .primary).flatMap {
                    try? XMPPacket(Data(block.value(of: $0))).text(.description)
                }
            details.copyright = block.text(PhotoEXIFEdit.Tag.copyright, in: .primary)
            return details
        }
        guard var first = pages.first else { return nil }
        first.laterPages = Array(pages.dropFirst())
        return first
    }

    @Test("A TIFF of two pages saved in both, undone and done again, with its attributes kept")
    func saved() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = tree.path("scan.tif")
        try Data(Writer.tiffFile([
            Writer.Page(primary: [(0x010E, .ascii("One"))]),
            Writer.Page(primary: [(0x8298, .ascii("Ann"))], strip: Array(repeating: 7, count: 11))
        ], order: .littleEndian)).write(to: URL(fileURLWithPath: path))
        try SavedFileFixture.dress(path)
        let look = try SavedFileFixture.look(path)
        let original = try #require(FileManager.default.contents(atPath: path))
        let store = ArchiveUndoStore(root: URL(fileURLWithPath: try tree.makeDir("store")))

        let outcome = PhotoMetadataSave.save(
            PhotoMetadata(caption: "Both pages"), toFileAt: path,
            expecting: ArchiveUndoWitness.current(ofFileAt: path),
            undoCopy: .init(store: store, live: []), reader: Self.reader
        )
        guard case let .success(.saved(undo?)) = outcome else {
            Issue.record("not saved: \(outcome)")
            return
        }
        let saved = try #require(FileManager.default.contents(atPath: path))
        let details = try #require(Self.reader(path))
        #expect(details.caption == "Both pages")
        #expect(details.laterPages.map(\.caption) == ["Both pages"])
        #expect(details.laterPages.map(\.copyright) == ["Ann"])
        #expect(try SavedFileFixture.look(path) == look)
        let record = UndoRecord(label: .saveFile, steps: [undo])
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(UndoJournal.revert(record.inverted, using: LocalBackend()).succeeded)
        #expect(FileManager.default.contents(atPath: path) == saved)
    }

    @Test("A file whose second page does not read back as edited is given its old bytes back")
    func secondPageDisagrees() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = tree.path("scan.tif")
        let original = Data(Writer.tiffFile([Writer.Page(), Writer.Page()]))
        try original.write(to: URL(fileURLWithPath: path))
        let outcome = PhotoMetadataSave.save(
            PhotoMetadata(caption: "Both pages"), toFileAt: path, expecting: nil, undoCopy: nil,
            reader: { path in
                var details = Self.reader(path)
                details?.laterPages[0].caption = nil
                return details
            }
        )
        #expect(outcome == .failure(.notReadBack))
        #expect(FileManager.default.contents(atPath: path) == original)
    }
}
