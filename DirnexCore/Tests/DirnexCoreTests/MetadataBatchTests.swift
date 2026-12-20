import Foundation
import Testing

@testable import DirnexCore

/// A change to several photos at once, run on files (PLAN.md §M46 ▸ Slice 8): each file through the save
/// Get Info uses for one, one record that puts every file back, the batch's own copies kept from the
/// store's pruning, and Stop and a failure leaving the rest as they were. Songs and the undo rules are
/// ``MetadataBatchSoundTests``'.
///
/// The photo reader stands in for ImageIO and reads the date and the place out of the EXIF the core wrote
/// (``MetadataBatchFixture``). The app's tests read through ImageIO itself.
@Suite("Metadata batch")
struct MetadataBatchTests {
    private typealias Batch = MetadataBatchFixture

    private static let paris = PhotoLocation(latitude: 48.858370, longitude: 2.294481)

    // MARK: - Photos

    @Test(
        "Photos: each date moves by the shift into the zone, an undated one takes only the place, one ⌘Z for all"
    )
    func photos() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = [
            try Batch.photo(in: tree, name: "a.jpg", taken: "2020:01:02 03:04:05"),
            try Batch.photo(in: tree, name: "b.jpg", taken: "2020:01:02 23:30:00"),
            try Batch.photo(in: tree, name: "c.jpg", taken: nil)
        ]
        let originals = Batch.contents(paths)
        let store = try Batch.store(in: tree)
        let edit = PhotoBatchEdit(
            shift: 2 * 3600,
            zone: .set(3600),
            place: .set(try #require(Self.paris))
        )

        let outcome = MetadataBatch.run(
            MetadataBatchJob(photo: edit, keepsUndo: true),
            files: try Batch.entries(paths),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(store)
        )
        #expect(outcome.changed == paths.map(VFSPath.local))
        #expect(outcome.undated == [.local(paths[2])])
        #expect(outcome.failures.isEmpty && outcome.skipped.isEmpty && outcome.withoutUndo.isEmpty)
        #expect(outcome.undo.count == 3)
        #expect(store.held().count == 3)

        let first = try Batch.read(paths[0])
        #expect(first.dateTaken == PhotoDate(
            year: 2020, month: 1, day: 2, hour: 5, minute: 4, second: 5, utcOffset: 3600
        ))
        #expect(try Batch.read(paths[1]).dateTaken == PhotoDate(
            year: 2020, month: 1, day: 3, hour: 1, minute: 30, second: 0, utcOffset: 3600
        ))
        #expect(try Batch.read(paths[2]).dateTaken == nil)
        for path in paths {
            let place = try #require(try Batch.read(path).location)
            #expect(abs(place.latitude - 48.858370) < 1e-6 && abs(place.longitude - 2.294481) < 1e-6)
        }

        let saved = Batch.contents(paths)
        let (undone, redo) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == originals)
        #expect(redo())
        #expect(Batch.contents(paths) == saved)
    }

    @Test(
        "Each photo's copy stays live for the next: the store gives way from the journal's oldest instead"
    )
    func keepsItsOwnCopies() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = try (1...3).map { try Batch.photo(
            in: tree,
            name: "p\($0).jpg",
            taken: "2021:06:0\($0) 12:00:00"
        ) }
        let sizes = try paths.map { try Batch.entry($0).byteSize }
        // Room for the three photos and nothing more, beside an older copy the journal still names.
        let store = try Batch.store(
            in: tree,
            budget: ArchiveUndoBudget(bytes: sizes.reduce(0, +) + 10)
        )
        let older = try #require(store.keep(Data(repeating: 7, count: 100), live: []))

        let outcome = MetadataBatch.run(
            MetadataBatchJob(photo: PhotoBatchEdit(shift: 60), keepsUndo: true),
            files: try Batch.entries(paths),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(store, live: [older])
        )
        #expect(outcome.undo.count == 3)
        let snapshots = UndoRecord(label: .changeAttributes, steps: outcome.undo).archiveSnapshotPaths
        #expect(snapshots.count == 3)
        for snapshot in snapshots {
            #expect(
                FileManager.default.fileExists(atPath: snapshot),
                "a copy the record names is gone"
            )
        }
        #expect(!FileManager.default.fileExists(atPath: older), "the journal's oldest gives way")
        let (undone, _) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
    }

    @Test(
        "A photo the reader cannot read fails alone; an undated one with only a shift is left unchanged"
    )
    func photoFailure() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let good = try Batch.photo(in: tree, name: "good.jpg", taken: "2022:02:02 10:00:00")
        let unreadable = try Batch.photo(
            in: tree,
            name: "unreadable.jpg",
            taken: "2022:02:02 11:00:00"
        )
        let undated = try Batch.photo(in: tree, name: "undated.jpg", taken: nil)
        let before = Batch.contents([unreadable, undated])
        let reader: MetadataBatch.PhotoReader = { $0.hasSuffix("unreadable.jpg") ? nil : Batch.reader(
            $0
        ) }

        let outcome = MetadataBatch.run(
            MetadataBatchJob(photo: PhotoBatchEdit(shift: -600), keepsUndo: true),
            files: try Batch.entries([unreadable, good, undated]),
            photoReader: reader,
            undoCopy: Batch.copy(try Batch.store(in: tree))
        )
        #expect(outcome.failures == [.init(path: .local(unreadable), reason: .photo(.unreadable))])
        #expect(outcome.changed == [.local(good)])
        #expect(outcome.unchanged == [.local(undated)] && outcome.undated == [.local(undated)])
        #expect(Batch.contents([unreadable, undated]) == before)
        #expect(try Batch.read(good).dateTaken?.hour == 9)
    }

    @Test(
        "Stop before the second file: the first keeps its edit and its undo, the rest are untouched"
    )
    func stop() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = try (1...3).map { try Batch.photo(
            in: tree,
            name: "p\($0).jpg",
            taken: "2021:06:0\($0) 12:00:00"
        ) }
        let originals = Batch.contents(paths)
        var asked = 0
        let outcome = MetadataBatch.run(
            MetadataBatchJob(photo: PhotoBatchEdit(shift: 3600), keepsUndo: true),
            files: try Batch.entries(paths),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(try Batch.store(in: tree)),
            isCancelled: {
                asked += 1
                return asked > 1
            }
        )
        #expect(outcome.wasCancelled)
        #expect(outcome.changed == [.local(paths[0])])
        #expect(outcome.undo.count == 1)
        #expect(Array(Batch.contents(paths).dropFirst()) == Array(originals.dropFirst()))
    }
}
