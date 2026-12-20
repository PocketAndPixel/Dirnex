import Foundation
import Testing

@testable import DirnexCore

/// A metadata batch run as a queued job (PLAN.md §M46 ▸ Slice 8, the app pass): through the queue with the
/// photo reader and the undo store it is given, its answer home on the report, and a Modified date the
/// same Save set kept on every file it wrote without costing Undo its way back.
@Suite("Metadata batch job")
struct MetadataBatchJobTests {
    private typealias Batch = MetadataBatchFixture
    private typealias Sound = SoundEditFixture

    private static let backend = LocalBackend()

    @Test("A queued batch changes its photos and songs and brings its undo steps home on the report")
    func queued() async throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = try Self.files(in: tree)
        let originals = Batch.contents(paths)
        let store = try Batch.store(in: tree)
        let queue = FileOperationQueue(
            backend: Self.backend,
            rewriteUndo: Batch.copy(store),
            photoReader: Batch.reader
        )

        let id = await queue.enqueue(try Self.operation(Self.job(), over: paths))
        await queue.waitUntilIdle()

        let finished = try #require(await queue.snapshot().jobs.first { $0.id == id })
        #expect(finished.status == .finished)
        let report = try #require(finished.report)
        let outcome = try #require(report.metadataBatch)
        #expect(outcome.changed == paths.map(VFSPath.local))
        #expect(outcome.failures.isEmpty && outcome.withoutUndo.isEmpty && !outcome.wasCancelled)
        #expect(report.completedItems == 2 && report.failures.isEmpty && report.outcomes.isEmpty)
        #expect(UndoRecord.transfer(kind: finished.kind, report: report) == nil)
        #expect(try Batch.read(paths[0]).dateTaken?.hour == 4)
        #expect(try Sound.tags(try #require(Sound.contents(paths[1]))).album == "A Made-Up Album")

        let (undone, _) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == originals)
    }

    @Test("A queue with no photo reader skips the photos and still changes the songs")
    func noReader() async throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = try Self.files(in: tree)
        let photo = try #require(Batch.contents([paths[0]]).first)
        let queue = FileOperationQueue(backend: Self.backend)

        await queue.enqueue(try Self.operation(Self.job(), over: paths))
        await queue.waitUntilIdle()

        let outcome = try #require(await queue.snapshot().jobs.first?.report?.metadataBatch)
        #expect(outcome.skipped == [.local(paths[0])] && outcome.failures.isEmpty)
        #expect(outcome.changed == [.local(paths[1])])
        #expect(outcome.withoutUndo == [.local(paths[1])] || outcome.undo.count == 1)
        #expect(Batch.contents([paths[0]]).first == photo)
    }

    @Test(
        "A Modified date the Save set holds on every file the batch wrote, and ⌘Z still finds each one"
    )
    func modified() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let paths = try Self.files(in: tree) + [
            try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "whole.flac")
        ]
        let originals = Batch.contents(paths)
        let dates = try paths.map(Self.modification)
        let set = Date(timeIntervalSince1970: 1_500_000_000.25)
        let job = Self.job(modified: set)
        let song = try #require(Sound.contents(paths[1]))
        let edit = try #require(job.sound)
        let plan = try Sound.plan(edit.applied(to: try Sound.metadata(song)), song)
        let patchBytes = try #require(plan).plan.edit.patches.byteCount

        let outcome = MetadataBatch.run(
            job,
            files: try Batch.entries(paths),
            photoReader: Batch.reader,
            undoCopy: Batch.copy(try Batch.store(in: tree)),
            // The second FLAC's patches go past the budget, so it keeps its whole old file.
            journalBudget: patchBytes,
            onProgress: { _ in },
            isCancelled: { false }
        )
        #expect(outcome.changed == paths.map(VFSPath.local))
        #expect(outcome.withoutUndo.isEmpty)
        let kinds = outcome.undo.map { step -> String in
            switch step {
            case .restoreSavedFile: "saved"
            case .restorePatchedFile: "patched"
            default: "other"
            }
        }
        #expect(kinds == ["saved", "patched", "saved"], "\(kinds)")
        for path in paths {
            #expect(try Self.modification(path) == set, "\(path)")
        }

        let (undone, redone) = try Batch.undoAndRedo(outcome.undo)
        #expect(undone)
        #expect(Batch.contents(paths) == originals)
        #expect(try paths.map(Self.modification) == dates)
        #expect(redone())
        #expect(try Batch.read(paths[0]).dateTaken?.hour == 4)
    }

    @Test(
        "A step the batch gave the Save's date expects the file as it is now; another step is left alone"
    )
    func restamped() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try tree.writeFile("a.bin", contents: "abc")
        let before = try #require(ArchiveUndoWitness.current(ofFileAt: path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        FileModificationDate.set(Date(timeIntervalSince1970: 1_000_000_000), ofFileAt: path)
        let now = try #require(ArchiveUndoWitness.current(ofFileAt: path))
        #expect(now != before)

        let saved = UndoStep.restoreSavedFile(
            file: .local(path), snapshot: .local("/x"), expected: before, restored: before
        )
        #expect(MetadataBatch.restamped(saved) == .restoreSavedFile(
            file: .local(path), snapshot: .local("/x"), expected: now, restored: before
        ))
        let patched = UndoStep.restorePatchedFile(
            file: .local(path), patches: [], expected: stamp, restored: stamp
        )
        let nowStamp = try #require(FileStamp.current(ofFileAt: path))
        #expect(MetadataBatch.restamped(patched) == .restorePatchedFile(
            file: .local(path), patches: [], expected: nowStamp, restored: stamp
        ))
        let other = UndoStep.restoreArchive(
            archive: .local(path), snapshot: .local("/x"), expected: before, restored: before
        )
        #expect(MetadataBatch.restamped(other) == other)
    }

    // MARK: - Fixtures

    /// A dated photo and a tagged FLAC.
    private static func files(in tree: TempTree) throws -> [String] {
        [
            try Batch.photo(in: tree, name: "a.jpg", taken: "2020:01:02 03:04:05"),
            try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "one.flac")
        ]
    }

    /// One hour later, and a made-up album.
    private static func job(modified: Date? = nil) -> MetadataBatchJob {
        MetadataBatchJob(
            photo: PhotoBatchEdit(shift: 3600),
            sound: SoundBatchEdit(fields: [.album], values: SoundMetadata(album: "A Made-Up Album")),
            keepsUndo: true,
            modified: modified
        )
    }

    private static func operation(_ job: MetadataBatchJob, over paths: [String]) throws -> FileOperation {
        FileOperation(
            kind: .metadataBatch(job),
            sources: try Batch.entries(paths),
            destinationDirectory: .local((paths[0] as NSString).deletingLastPathComponent)
        )
    }

    private static func modification(_ path: String) throws -> Date {
        try #require(
            try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        )
    }
}
