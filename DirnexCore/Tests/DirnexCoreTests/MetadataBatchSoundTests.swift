import Foundation
import Testing

@testable import DirnexCore

/// A change to several songs at once, run on files (PLAN.md §M46 ▸ Slice 8), and the rules that decide
/// whether a batch keeps an undo: its songs' patches journaled up to a budget for the whole batch, nothing
/// journaled for a batch the user agreed cannot be undone, and the files a missing store left without one.
@Suite("Metadata batch songs and undo")
struct MetadataBatchSoundTests {
    private typealias Batch = MetadataBatchFixture
    private typealias Sound = SoundEditFixture

    // MARK: - Songs

    @Test(
        "Songs: album and artist set in a FLAC, an MP3 and an M4A, the rest kept, a text file skipped"
    )
    func songs() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = [
            try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "one.flac"),
            try Sound.write(Sound.bytes("lavf-cbr.mp3"), in: tree, name: "two.mp3"),
            try Sound.write(Sound.bytes("lavf-tagged.m4a"), in: tree, name: "three.m4a")
        ]
        let notes = try Sound.write(Data("not a song".utf8), in: tree, name: "notes.txt")
        let originals = Batch.contents(paths)
        let titles = try paths.map { try Sound.tags(try #require(Sound.contents($0))).title }
        var progress: [Int] = []

        let outcome = MetadataBatch.run(
            MetadataBatchJob(
                sound: SoundBatchEdit(
                    fields: [.album, .artist],
                    values: SoundMetadata(artist: "Somebody Else", album: "A Made-Up Album")
                ),
                keepsUndo: true
            ),
            files: try Batch.entries(paths + [notes]),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(try Batch.store(in: tree)),
            onProgress: { progress.append($0.completedItems) }
        )
        #expect(outcome.changed == paths.map(VFSPath.local))
        #expect(outcome.skipped == [.local(notes)])
        #expect(outcome.failures.isEmpty && outcome.withoutUndo.isEmpty)
        #expect(outcome.undo.count == 3)
        #expect(progress == [0, 1, 2, 3, 4])
        for (path, title) in zip(paths, titles) {
            let tags = try Sound.tags(try #require(Sound.contents(path)))
            #expect(tags.album == "A Made-Up Album" && tags.artist == "Somebody Else")
            #expect(tags.title == title)
        }
        let (undone, _) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == originals)
    }

    @Test(
        "Past the batch's journal budget a song keeps its old file in the store rather than the journal"
    )
    func journalBudget() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = [
            try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "one.flac"),
            try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "two.flac")
        ]
        let original = try #require(Sound.contents(paths[0]))
        let store = try Batch.store(in: tree)
        let edit = SoundBatchEdit(fields: [.genre], values: SoundMetadata(genre: "Ambient"))
        // The first song's patches fit in the budget; the second's do not.
        let patchBytes = try #require(
            try Sound.plan(edit.applied(to: try Sound.metadata(original)), original)
        ).plan.edit
            .patches.byteCount
        let outcome = MetadataBatch.run(
            MetadataBatchJob(sound: edit, keepsUndo: true),
            files: try Batch.entries(paths),
            photoReader: nil,
            undoCopy: Batch.copy(store),
            journalBudget: patchBytes,
            onProgress: { _ in },
            isCancelled: { false }
        )
        #expect(outcome.undo.count == 2)
        guard outcome.undo.count == 2,
              case .restorePatchedFile = outcome.undo[0],
              case .restoreSavedFile = outcome.undo[1]
        else {
            Issue.record("expected the journal, then the store: \(outcome.undo)")
            return
        }
        #expect(store.held().count == 1)
        let (undone, _) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == [original, original])
    }

    // MARK: - Undo kept or not

    @Test(
        "A batch that keeps no undo journals nothing and keeps no copy; one with no store says which it lost"
    )
    func withoutUndo() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let photo = try Batch.photo(in: tree, name: "photo.jpg", taken: "2020:01:02 03:04:05")
        let song = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        let store = try Batch.store(in: tree)
        let edit = (photo: PhotoBatchEdit(place: .remove), sound: SoundBatchEdit(
            fields: [.comment],
            values: SoundMetadata(comment: "Batch")
        ))

        let none = MetadataBatch.run(
            MetadataBatchJob(photo: edit.photo, sound: edit.sound, keepsUndo: false),
            files: try Batch.entries([photo, song]),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(store)
        )
        #expect(none.changed.count == 2)
        #expect(none.undo.isEmpty && none.withoutUndo.isEmpty)
        #expect(store.held().isEmpty)
        #expect(try Batch.read(photo).location == nil)

        let photo2 = try Batch.photo(in: tree, name: "photo2.jpg", taken: "2020:01:02 03:04:05")
        let song2 = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song2.flac")
        let noStore = MetadataBatch.run(
            MetadataBatchJob(photo: edit.photo, sound: edit.sound, keepsUndo: true),
            files: try Batch.entries([photo2, song2]),
            photoReader: Batch.reader,
            undoCopy: { nil }
        )
        #expect(noStore.changed.count == 2)
        #expect(
            noStore.withoutUndo == [.local(photo2)],
            "the photo needed the store; the song journaled"
        )
        #expect(noStore.undo.count == 1)
    }

    @Test(
        "A batch is undoable while every file fits in the store at once and the count in the journal"
    )
    func undoability() {
        let budget = ArchiveUndoBudget(bytes: 1000)
        #expect(MetadataBatchJob.canUndo(fileCount: 3, totalBytes: 1000, budget: budget))
        #expect(!MetadataBatchJob.canUndo(fileCount: 3, totalBytes: 1001, budget: budget))
        #expect(MetadataBatchJob.canUndo(fileCount: MetadataBatchJob.undoFileLimit, totalBytes: 0))
        #expect(
            !MetadataBatchJob.canUndo(fileCount: MetadataBatchJob.undoFileLimit + 1, totalBytes: 0)
        )
    }
}
