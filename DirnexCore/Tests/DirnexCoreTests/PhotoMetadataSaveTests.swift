import Foundation
import Testing

@testable import DirnexCore

/// A photo's metadata saved into the file (PLAN.md §M46 ▸ Slice 5): in place, read back by the core and
/// by the reader, undone from the store's copy, and given its old bytes back when anything goes wrong.
///
/// The reader stands in for ImageIO, which the core does not import: it answers the details the file
/// had before, or those an edit asked for once its bytes have changed. The app's tests read the saved
/// file through ImageIO itself.
@Suite("Photo metadata save")
struct PhotoMetadataSaveTests {
    private typealias Fixture = SavedFileFixture
    private typealias Writer = PhotoTestWriter

    private let backend = LocalBackend()

    private static func originalDetails() -> PhotoDetails {
        var details = PhotoDetails()
        details.orientation = 6
        details.cameraMake = "Example"
        details.dateTaken = PhotoDate(year: 2020, month: 1, day: 2, hour: 3, minute: 4, second: 5)
        details.caption = "An old caption"
        details.creators = ["Old Artist"]
        return details
    }

    private static func edited() -> PhotoMetadata {
        var edited = PhotoMetadata(originalDetails())
        edited.title = "A new title"
        edited.location = PhotoLocation(latitude: 48.858370, longitude: 2.294481)
        return edited
    }

    /// The details a reader gives once the edit is in.
    private static func details(_ edited: PhotoMetadata, over details: PhotoDetails) -> PhotoDetails {
        var details = details
        details.dateTaken = edited.dateTaken
        details.location = edited.location
        details.title = edited.title
        details.caption = edited.caption
        details.keywords = edited.keywords
        details.rating = edited.rating
        details.creators = edited.creators
        details.copyright = edited.copyright
        return details
    }

    /// A reader that answers the original's details for the original's bytes, and the edit's for any
    /// other, or the original's always where `seesEdit` is false.
    private static func reader(original bytes: Data, seesEdit: Bool = true) -> PhotoMetadataSave.Reader {
        { path in
            guard let now = FileManager.default.contents(atPath: path) else { return nil }
            return now == bytes || !seesEdit ? originalDetails() : details(
                edited(),
                over: originalDetails()
            )
        }
    }

    private static func photo(in tree: TempTree, name: String = "photo.jpg") throws -> String {
        let jpeg = Writer.JPEG(segments: [
            Writer.app0(), Writer.exif(Writer.cameraTIFF().bytes()), (0xFE, Array("A comment".utf8))
        ])
        let path = tree.path(name)
        try Data(jpeg.bytes()).write(to: URL(fileURLWithPath: path))
        return path
    }

    private static func store(in tree: TempTree) throws -> ArchiveUndoStore {
        ArchiveUndoStore(root: URL(fileURLWithPath: try tree.makeDir("store")))
    }

    @Test(
        "Saved: the file holds the edit, keeps its inode and attributes, its date moves, and ⌘Z and ⇧⌘Z swap"
    )
    func saved() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        try Fixture.dress(path)
        try tree.setModificationDate("photo.jpg", to: Date(timeIntervalSince1970: 1_700_000_000.25))
        let before = try Fixture.look(path)
        let original = try #require(FileManager.default.contents(atPath: path))
        let witness = ArchiveUndoWitness.current(ofFileAt: path)
        let store = try Self.store(in: tree)

        let outcome = PhotoMetadataSave.save(
            Self.edited(),
            toFileAt: path,
            expecting: witness,
            undoCopy: .init(store: store, live: []),
            reader: Self.reader(original: original)
        )
        guard case let .success(.saved(undo?)) = outcome else {
            Issue.record("not saved: \(outcome)")
            return
        }
        let saved = try #require(FileManager.default.contents(atPath: path))
        let file = try JPEGMetadataFile([UInt8](saved))
        #expect(try XMPPacket(try #require(file.copies.xmp)).text(.title) == "A new title")
        #expect(try EXIFBlock(try #require(file.copies.exif)).directories[.gps] != nil)
        #expect(try Fixture.look(path) == before)
        #expect(ArchiveUndoWitness.current(ofFileAt: path) != witness, "the date moves")

        let record = UndoRecord(label: .saveFile, steps: [undo])
        let journalled = try JSONDecoder().decode(
            UndoRecord.self,
            from: JSONEncoder().encode(record)
        )
        #expect(UndoJournal.revert(journalled, using: backend).succeeded)
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(try Fixture.look(path).inode == before.inode)
        #expect(UndoJournal.revert(journalled.inverted, using: backend).succeeded)
        #expect(FileManager.default.contents(atPath: path) == saved)
    }

    @Test("An edit that changes nothing writes nothing")
    func unchanged() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let stamp = FileStamp.current(ofFileAt: path)
        let outcome = PhotoMetadataSave.save(
            PhotoMetadata(Self.originalDetails()),
            toFileAt: path,
            expecting: nil,
            undoCopy: nil,
            reader: Self.reader(original: original)
        )
        #expect(outcome == .success(.unchanged))
        #expect(FileStamp.current(ofFileAt: path) == stamp)
    }

    @Test("A file changed since it was read is not written")
    func changedSinceRead() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let witness = ArchiveUndoWitness.current(ofFileAt: path)
        try tree.setModificationDate("photo.jpg", to: Date(timeIntervalSince1970: 1_600_000_000))
        let outcome = PhotoMetadataSave.save(
            Self.edited(), toFileAt: path, expecting: witness, undoCopy: nil,
            reader: Self.reader(original: original)
        )
        #expect(outcome == .failure(.changedSinceRead))
        #expect(FileManager.default.contents(atPath: path) == original)
    }

    @Test(
        "A write that fails partway leaves the bytes and time as they were, and no copy in the store"
    )
    func failsPartway() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let stamp = FileStamp.current(ofFileAt: path)
        let store = try Self.store(in: tree)
        let outcome = PhotoMetadataSave.save(
            Self.edited(),
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: []),
            reader: Self.reader(original: original)
        ) { descriptor, data in
            _ = InPlaceFileWrite.writeAll(descriptor, data.prefix(data.count / 2))
            return ENOSPC
        }
        #expect(outcome == .failure(.failed(.fromErrno(ENOSPC, path: .local(path)))))
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
        #expect(store.held().isEmpty)
    }

    @Test("A file the reader does not read as edited is given its old bytes back")
    func readerDisagrees() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let stamp = FileStamp.current(ofFileAt: path)
        let store = try Self.store(in: tree)
        let outcome = PhotoMetadataSave.save(
            Self.edited(),
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: []),
            reader: Self.reader(original: original, seesEdit: false)
        )
        #expect(outcome == .failure(.notReadBack))
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
        #expect(store.held().isEmpty)
    }

    @Test(
        "A write that changes a byte the edit did not name is given its old bytes back, whatever the reader says"
    )
    func coreDisagrees() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.photo(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let outcome = PhotoMetadataSave.save(
            Self.edited(),
            toFileAt: path,
            expecting: nil,
            undoCopy: nil,
            reader: Self.reader(original: original)
        ) { descriptor, data in
            // The comment's text comes out in other letters.
            var data = data
            if let range = data.range(of: Data("A comment".utf8)) {
                data.replaceSubrange(range, with: Data("A COMMENT".utf8))
            }
            return InPlaceFileWrite.writeAll(descriptor, data)
        }
        #expect(outcome == .failure(.notReadBack))
        #expect(FileManager.default.contents(atPath: path) == original)
    }

    @Test("A file the edit cannot be written into is refused before anything is written")
    func refused() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try tree.writeFile("picture.png", contents: "\u{89}PNG\r\n\u{1A}\n and the rest")
        #expect(!PhotoMetadataSave.canEdit(fileAt: path))
        #expect(PhotoMetadataSave.canEdit(fileAt: try Self.photo(in: tree)))
        let original = try #require(FileManager.default.contents(atPath: path))
        let outcome = PhotoMetadataSave.save(
            Self.edited(), toFileAt: path, expecting: nil, undoCopy: nil,
            reader: { _ in Self.originalDetails() }
        )
        #expect(outcome == .failure(.refused(.unsupportedFormat)))
        #expect(FileManager.default.contents(atPath: path) == original)
        let unread = PhotoMetadataSave.save(
            Self.edited(), toFileAt: try Self.photo(in: tree, name: "other.jpg"), expecting: nil,
            undoCopy: nil,
            reader: { _ in nil }
        )
        #expect(unread == .failure(.unreadable))
    }
}
