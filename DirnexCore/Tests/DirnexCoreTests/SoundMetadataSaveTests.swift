import Foundation
import Testing

@testable import DirnexCore

/// A song's tags saved into the file (PLAN.md §M46 ▸ Slice 6): in place, its inode and everything on it
/// kept, read back by the core, undone from the journal or from the store's copy, and given its old bytes
/// back when anything goes wrong.
@Suite("Sound metadata save")
struct SoundMetadataSaveTests {
    private typealias Fixture = SavedFileFixture
    private typealias Sound = SoundEditFixture

    private let backend = LocalBackend()

    /// Undoes `undo` through the journal's own encoding, then redoes it, checking the file each way.
    private func undoAndRedo(_ undo: UndoStep, path: String, original: Data, saved: Data) throws {
        let written = try JSONEncoder().encode(UndoRecord(label: .changeAttributes, steps: [undo]))
        let record = try JSONDecoder().decode(UndoRecord.self, from: written)
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(Sound.contents(path) == original)
        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(Sound.contents(path) == saved)
    }

    @Test(
        "FLAC in place: the edit read back, inode and attributes kept, the date moved, ⌘Z and ⇧⌘Z from the journal"
    )
    func flacInPlace() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        try Fixture.dress(path)
        try tree.setModificationDate("song.flac", to: Date(timeIntervalSince1970: 1_700_000_000.25))
        let before = try Fixture.look(path)
        let original = try #require(Sound.contents(path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        let store = try Sound.store(in: tree)

        let outcome = SoundMetadataSave.save(
            try Sound.retitled(atPath: path, "Четвёртый трек"),
            toFileAt: path,
            expecting: stamp.witness,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restorePatchedFile = undo else {
            Issue.record("not saved in place: \(outcome)")
            return
        }
        let saved = try #require(Sound.contents(path))
        #expect(saved.count == original.count)
        #expect(try Sound.tags(saved).title == "Четвёртый трек")
        #expect(try Fixture.look(path) == before)
        #expect(FileStamp.current(ofFileAt: path)?.seconds != stamp.seconds, "the date moves")
        #expect(store.held().isEmpty, "a journaled edit keeps no copy")
        try undoAndRedo(undo, path: path, original: original, saved: saved)
        #expect(try Fixture.look(path) == before)
    }

    @Test("MP3 with no room: written whole into the same file, and undone from the store's copy")
    func mp3Whole() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lame-vbr.mp3"), in: tree, name: "song.mp3")
        try Fixture.dress(path)
        let before = try Fixture.look(path)
        let original = try #require(Sound.contents(path))
        let store = try Sound.store(in: tree)

        let outcome = SoundMetadataSave.save(
            try Sound.retitled(atPath: path, "Track Five, Remastered in 2024"),
            toFileAt: path,
            expecting: ArchiveUndoWitness.current(ofFileAt: path),
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restoreSavedFile = undo else {
            Issue.record("not saved whole: \(outcome)")
            return
        }
        let saved = try #require(Sound.contents(path))
        #expect(saved.count > original.count + 4096)
        #expect(try Sound.tags(saved).title == "Track Five, Remastered in 2024")
        #expect(try Fixture.look(path) == before, "the same file, not a new one")
        #expect(store.held().count == 1)
        try undoAndRedo(undo, path: path, original: original, saved: saved)
        #expect(try Fixture.look(path).inode == before.inode)
    }

    @Test(
        "M4A with moov last: the file's end written again, and with no store the edit lands without an undo"
    )
    func m4aTail() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-tagged.m4a"), in: tree, name: "song.m4a")
        let inode = try Fixture.look(path).inode
        let outcome = SoundMetadataSave.save(
            try Sound.retitled(atPath: path, "A Longer Title"),
            toFileAt: path,
            expecting: nil,
            undoCopy: nil
        )
        #expect(outcome == .success(.saved(undo: nil)))
        #expect(try Sound.tags(try #require(Sound.contents(path))).title == "A Longer Title")
        #expect(try Fixture.look(path).inode == inode)
    }

    @Test("An edit of patches past 256 KiB keeps the old file in the store rather than the journal")
    func largePatches() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let data = SoundEditFixture.mintedFLAC(["TITLE=A"], padding: 1 << 20)
        let path = try Sound.write(data, in: tree, name: "song.flac")
        let store = try Sound.store(in: tree)
        var edited = try Sound.metadata(data)
        let long = String(repeating: "x", count: 60 * 1024)
        edited.title = long
        edited.artist = long
        edited.album = long
        edited.composer = long
        edited.comment = long
        let outcome = SoundMetadataSave.save(
            edited,
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restoreSavedFile = undo else {
            Issue.record("not kept in the store: \(outcome)")
            return
        }
        let saved = try #require(Sound.contents(path))
        #expect(saved.count == data.count, "the padding took it")
        try undoAndRedo(undo, path: path, original: data, saved: saved)
    }

    @Test("An edit that changes nothing writes nothing")
    func unchanged() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-cbr.mp3"), in: tree, name: "song.mp3")
        let stamp = FileStamp.current(ofFileAt: path)
        let edited = try Sound.metadata(try #require(Sound.contents(path)))
        #expect(
            SoundMetadataSave.save(edited, toFileAt: path, expecting: nil, undoCopy: nil) == .success(
                .unchanged
            )
        )
        #expect(FileStamp.current(ofFileAt: path) == stamp)
    }

    @Test("A symlink's edit lands in the file it names, and the undo names that file")
    func symlink() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        try tree.symlink("link.flac", to: path)
        let outcome = SoundMetadataSave.save(
            try Sound.retitled(atPath: path, "Linked"),
            toFileAt: tree.path("link.flac"),
            expecting: nil,
            undoCopy: nil
        )
        guard case let .success(.saved(.restorePatchedFile(file, _, _, _)?)) = outcome else {
            Issue.record("not saved: \(outcome)")
            return
        }
        #expect(file == .local(ComparedFileSave.resolvedPath(path) ?? path))
        #expect(
            try FileManager.default.destinationOfSymbolicLink(atPath: tree.path("link.flac")) == path
        )
        #expect(try Sound.tags(try #require(Sound.contents(path))).title == "Linked")
    }

    @Test("Which files it saves into: FLAC, MP3 and M4A, not a film, a QuickTime movie or text")
    func canEdit() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        for name in [
            "lavf-tagged.flac",
            "lame-vbr.mp3",
            "lavf-cbr.mp3",
            "lavf-tagged.m4a",
            "lavf-faststart.m4a"
        ] {
            #expect(
                SoundMetadataSave.canEdit(fileAt: try SoundDetailsTests.url(name).path),
                "\(name)"
            )
        }
        let movie = MP4TestWriter.box("ftyp", Array("qt  ".utf8), [0, 0, 0, 0]) + MP4TestWriter.box(
            "moov"
        )
        let film = try Sound.write(Data(movie), in: tree, name: "film.mov")
        let text = try tree.writeFile("notes.txt", contents: "Not a song at all, only some words.")
        let matroska = try Sound.write(MatroskaEditFixture().data, in: tree, name: "film.mkv")
        #expect(!SoundMetadataSave.canEdit(fileAt: film))
        #expect(!SoundMetadataSave.canEdit(fileAt: text))
        #expect(!SoundMetadataSave.canEdit(fileAt: matroska))
        #expect(!SoundMetadataSave.canEdit(fileAt: tree.path("missing.mp3")))
    }
}
