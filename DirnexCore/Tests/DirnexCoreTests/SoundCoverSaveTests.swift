import Foundation
import Testing

@testable import DirnexCore

/// A song's cover written into an M4A's `covr` item (PLAN.md §M46 ▸ Slice 10), saved into the file with
/// its undo, and set across several songs at once.
@Suite("Sound cover save")
struct SoundCoverSaveTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = MP4TestWriter
    private typealias Batch = MetadataBatchFixture

    // MARK: - M4A

    @Test("M4A with moov last: FFmpeg's PNG replaced by a JPEG of data type 13, the sound unmoved")
    func m4aReplaced() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let jpeg = try Fixture.jpeg()
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        let moov = try Fixture.box(["moov"], in: data)
        #expect(plan.edit.tailStart == UInt64(moov.start))
        #expect(try Fixture.coverBoxes(saved) == [Data(Fixture.mp4Picture(type: 13, jpeg.data))])
        #expect(try Fixture.items(saved) == Fixture.items(data))
        #expect(try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data))
        #expect(try Fixture.pictures(saved) == [jpeg.data])
        #expect(SoundMetadata(try Fixture.tags(saved)) == SoundMetadata(try Fixture.tags(data)))
    }

    @Test(
        "M4A with moov first and no room for the difference: the sound moved, every chunk offset with it"
    )
    func m4aFaststart() throws {
        let data = try Fixture.bytes("lavf-faststart.m4a")
        let jpeg = try Fixture.jpeg()
        let growth = jpeg.data.count - (try Fixture.pictures(data).first?.count ?? 0)
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        #expect(!plan.edit.keepsLength)
        #expect(
            try Fixture.chunkOffsets(saved) == Fixture.chunkOffsets(data).map { $0 + growth + 4096 }
        )
        #expect(try Fixture.sound(saved) == Fixture.sound(data))
        #expect(try Fixture.pictures(saved) == [jpeg.data])
    }

    @Test("M4A: the cover taken away takes its covr item, and a cover added to none makes one last")
    func m4aRemovedAndAdded() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let (removed, _) = try Fixture.saved(Fixture.metadata(data), cover: .remove, data)
        #expect(try Fixture.items(removed) == Fixture.items(data).filter { $0 != "covr" })
        #expect(try Fixture.tags(removed).pictures.isEmpty)

        let png = try Fixture.png()
        let (added, _) = try Fixture.saved(Fixture.metadata(removed), cover: .set(png), removed)
        #expect(try Fixture.items(added).last == "covr")
        #expect(try Fixture.coverBoxes(added) == [Data(Fixture.mp4Picture(type: 14, png.data))])
    }

    @Test(
        "M4A with two pictures in covr: the first replaced and put first, the second kept after it"
    )
    func m4aTwo() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let jpeg = try Fixture.jpeg()
        let item = try Fixture.box(["moov", "udta", "meta", "ilst", "covr"], in: data)
        let growing = try [
            ["moov"],
            ["moov", "udta"],
            ["moov", "udta", "meta"],
            ["moov", "udta", "meta", "ilst"]
        ]
        .map { try Fixture.box($0, in: data) } + [item]
        let second = Fixture.mp4Picture(type: 13, jpeg.data)
        let two = Fixture.inserting(second, into: data, at: item.end, growing: growing)
        #expect(try Fixture.pictures(two).count == 2)

        let other = try #require(
            SoundCover(data: Fixture.mintedPNG(width: 10, height: 10, colorType: 2))
        )
        let (saved, _) = try Fixture.saved(Fixture.metadata(two), cover: .set(other), two)
        #expect(
            try Fixture.coverBoxes(saved) == [
                Data(Fixture.mp4Picture(type: 14, other.data)),
                Data(second)
            ]
        )

        let (removed, _) = try Fixture.saved(Fixture.metadata(two), cover: .remove, two)
        #expect(try Fixture.coverBoxes(removed) == [Data(second)])
        #expect(try Fixture.items(removed) == Fixture.items(data))
    }

    @Test(
        "M4A with QuickTime's keyed artwork beside covr: refused, since the readers' order would not be covr's"
    )
    func m4aKeyedArtwork() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let jpeg = try Fixture.jpeg()
        let handler = Writer.box(
            "hdlr",
            Writer.be32(0),
            Writer.be32(0),
            Array("mdta".utf8),
            [UInt8](repeating: 0, count: 13)
        )
        let keys = Writer.box(
            "keys",
            Writer.be32(0),
            Writer.be32(1),
            Writer.box("mdta", Array("com.apple.quicktime.artwork".utf8))
        )
        let value = Writer.box("data", Writer.be32(13), Writer.be32(0), [UInt8](jpeg.data))
        let list = Writer.box("ilst", Writer.be32(8 + value.count), Writer.be32(1), value)
        let keyed = try MP4FilmFixture.appendingToMovie(
            Writer.box("meta", handler, keys, list),
            data
        )
        #expect(try Fixture.pictures(keyed).count == 2)

        let other = try #require(
            SoundCover(data: Fixture.mintedPNG(width: 10, height: 10, colorType: 2))
        )
        #expect(throws: SoundEditRefusal.unusualTag) {
            try Fixture.plan(Fixture.metadata(keyed), cover: .set(other), keyed)
        }
        #expect(throws: SoundEditRefusal.unusualTag) {
            try Fixture.plan(Fixture.metadata(keyed), cover: .remove, keyed)
        }
        var retitled = try Fixture.metadata(keyed)
        retitled.title = "Still Written"
        let (saved, _) = try Fixture.saved(retitled, keyed)
        #expect(try Fixture.pictures(saved) == Fixture.pictures(keyed), "a text edit keeps both")
    }

    // MARK: - Save

    @Test("FLAC: a cover replaced in place keeps the file and journals its patches, ⌘Z and ⇧⌘Z")
    func flacSaved() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Fixture.write(Fixture.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        try SavedFileFixture.dress(path)
        let before = try SavedFileFixture.look(path)
        let original = try #require(Fixture.contents(path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        let store = try Fixture.store(in: tree)
        let jpeg = try Fixture.jpeg()

        let outcome = SoundMetadataSave.save(
            try Fixture.metadata(original),
            cover: .set(jpeg),
            toFileAt: path,
            expecting: stamp.witness,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restorePatchedFile = undo else {
            Issue.record("not saved in place: \(outcome)")
            return
        }
        let saved = try #require(Fixture.contents(path))
        #expect(saved.count == original.count)
        #expect(try Fixture.pictures(saved) == [jpeg.data])
        #expect(try SavedFileFixture.look(path) == before)
        #expect(store.held().isEmpty)
        try undoAndRedo(undo, path: path, original: original, saved: saved)

        let again = SoundMetadataSave.save(
            try Fixture.metadata(saved),
            cover: .set(jpeg),
            toFileAt: path,
            expecting: nil,
            undoCopy: nil
        )
        #expect(again == .success(.unchanged), "the cover it already has")
    }

    @Test(
        "MP3 with a cover past its padding: written whole into the same file, undone from the store's copy"
    )
    func mp3Saved() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Fixture.write(Fixture.bytes("lavf-cbr.mp3"), in: tree, name: "song.mp3")
        let inode = try SavedFileFixture.look(path).inode
        let original = try #require(Fixture.contents(path))
        let store = try Fixture.store(in: tree)
        let cover = try #require(
            SoundCover(data: Fixture.mintedJPEG(width: 600, height: 600) + Data(count: 300 * 1024))
        )

        let outcome = SoundMetadataSave.save(
            try Fixture.metadata(original),
            cover: .set(cover),
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restoreSavedFile = undo else {
            Issue.record("not kept in the store: \(outcome)")
            return
        }
        let saved = try #require(Fixture.contents(path))
        #expect(try Fixture.pictures(saved) == [cover.data])
        #expect(try SavedFileFixture.look(path).inode == inode)
        #expect(store.held().count == 1)
        try undoAndRedo(undo, path: path, original: original, saved: saved)
    }

    /// Undoes `undo` through the journal's own encoding, then redoes it, checking the file each way.
    private func undoAndRedo(_ undo: UndoStep, path: String, original: Data, saved: Data) throws {
        let backend = LocalBackend()
        let written = try JSONEncoder().encode(UndoRecord(label: .changeAttributes, steps: [undo]))
        let record = try JSONDecoder().decode(UndoRecord.self, from: written)
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(Fixture.contents(path) == original)
        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(Fixture.contents(path) == saved)
    }

    // MARK: - Several songs

    @Test(
        "A batch sets one cover in a FLAC, an MP3 and an M4A, leaves it on a second run, and takes it away"
    )
    func batch() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = [
            try Fixture.write(Fixture.bytes("lavf-tagged.flac"), in: tree, name: "one.flac"),
            try Fixture.write(Fixture.bytes("lame-vbr.mp3"), in: tree, name: "two.mp3"),
            try Fixture.write(Fixture.bytes("lavf-tagged.m4a"), in: tree, name: "three.m4a")
        ]
        let originals = Batch.contents(paths)
        let titles = try paths.map { try Fixture.tags(try #require(Fixture.contents($0))).title }
        let jpeg = try Fixture.jpeg()
        let store = try Batch.store(in: tree)
        // The journal names each earlier batch's copies as live, so the store keeps them.
        var live: [String] = []
        func run(_ cover: SoundCoverEdit) throws -> MetadataBatchOutcome {
            let outcome = MetadataBatch.run(
                MetadataBatchJob(sound: SoundBatchEdit(cover: cover), keepsUndo: true),
                files: try Batch.entries(paths),
                photoReader: Batch.reader,
                undoCopy: Batch.copy(store, live: live),
                onProgress: { _ in }
            )
            live += UndoRecord(label: .changeAttributes, steps: outcome.undo).archiveSnapshotPaths
            return outcome
        }
        #expect(!SoundBatchEdit(cover: .remove).isEmpty)

        let set = try run(.set(jpeg))
        #expect(set.changed == paths.map(VFSPath.local))
        #expect(set.failures.isEmpty && set.withoutUndo.isEmpty)
        for (path, title) in zip(paths, titles) {
            let saved = try #require(Fixture.contents(path))
            #expect(try Fixture.pictures(saved) == [jpeg.data])
            #expect(try Fixture.tags(saved).title == title)
        }
        let setFiles = Batch.contents(paths)

        let again = try run(.set(jpeg))
        #expect(again.changed.isEmpty && again.unchanged == paths.map(VFSPath.local))

        let gone = try run(.remove)
        #expect(gone.changed == paths.map(VFSPath.local))
        for path in paths {
            #expect(try Fixture.tags(try #require(Fixture.contents(path))).pictures.isEmpty)
        }
        let (undone, _) = try Batch.undoAndRedo(gone.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == setFiles)
        let (undoneSet, _) = try Batch.undoAndRedo(set.undo)
        #expect(undoneSet)
        #expect(Batch.contents(paths) == originals)
    }
}
