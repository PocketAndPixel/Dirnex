import Foundation
import Testing

@testable import DirnexCore

/// The film rewrite as a queued job, and Get Info's Save of a film edit with its attributes (PLAN.md
/// §M46 ▸ Slice 4, the app pass): the queue's report carries the undo step home, keeps a date the Save
/// set, stops on Stop, refuses a film changed meanwhile, and one ⌘Z takes back a film edit and a
/// Modified date saved together.
@Suite("Matroska rewrite job")
struct MatroskaRewriteJobTests {
    private let backend = LocalBackend()

    private static func film(in tree: TempTree, data: Data = MatroskaEditFixture().data) throws -> String {
        let path = tree.path("film.mkv")
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private static func read(_ path: String) throws -> MatroskaMetadata {
        try MatroskaMetadata(MatroskaFile(source: FileByteSource(url: URL(fileURLWithPath: path))))
    }

    /// An edit the fixture's head has no room for.
    private static func tooLong(_ path: String) throws -> MatroskaMetadata {
        var edited = try read(path)
        edited.title = String(repeating: "A made-up title. ", count: 30)
        return edited
    }

    private func operation(_ job: MatroskaRewriteJob, in tree: TempTree) throws -> FileOperation {
        FileOperation(
            kind: .matroskaRewrite(job),
            sources: [try backend.stat(at: .local(job.path))],
            destinationDirectory: tree.vfsPath()
        )
    }

    // MARK: - The queued rewrite

    @Test("A queued rewrite saves the film and brings its undo step home on the report")
    func queued() async throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let original = try #require(FileManager.default.contents(atPath: path))
        let edited = try Self.tooLong(path)
        let store = ArchiveUndoStore(root: URL(fileURLWithPath: try tree.makeDir("store")))
        let queue = FileOperationQueue(
            backend: backend,
            rewriteUndo: { .init(store: store, live: []) }
        )

        let job = MatroskaRewriteJob(
            path: path,
            edited: edited,
            witness: ArchiveUndoWitness.current(ofFileAt: path)
        )
        let id = await queue.enqueue(try operation(job, in: tree))
        await queue.waitUntilIdle()

        let finished = try #require(await queue.snapshot().jobs.first { $0.id == id })
        #expect(finished.status == .finished)
        let report = try #require(finished.report)
        #expect(report.failures.isEmpty && report.outcomes.isEmpty)
        #expect(report.completedItems == 1)
        guard case let .success(.saved(undo?)) = report.matroskaRewrite else {
            Issue.record("not rewritten: \(String(describing: report.matroskaRewrite))")
            return
        }
        #expect(try Self.read(path).normalized == edited.normalized)
        #expect(UndoRecord.transfer(kind: finished.kind, report: report) == nil)

        let record = UndoRecord(label: .changeAttributes, steps: [undo])
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(FileManager.default.contents(atPath: path) == original)
    }

    @Test("A queue given no undo store rewrites the film with no way back")
    func noStore() async throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let edited = try Self.tooLong(path)
        let queue = FileOperationQueue(backend: backend)

        await queue.enqueue(
            try operation(MatroskaRewriteJob(path: path, edited: edited, witness: nil), in: tree)
        )
        await queue.waitUntilIdle()

        let report = try #require(await queue.snapshot().jobs.first?.report)
        #expect(report.matroskaRewrite == .success(.saved(undo: nil)))
        #expect(try Self.read(path).normalized == edited.normalized)
    }

    @Test("The rewrite reports its bytes, and keeps the modification date its Save set")
    func progressAndDate() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let date = Date(timeIntervalSince1970: 1_600_000_000.375)
        let job = MatroskaRewriteJob(
            path: path,
            edited: try Self.tooLong(path),
            witness: nil,
            modified: date
        )
        let heard = Heard()

        let report = MatroskaRewriteRunner.run(
            try operation(job, in: tree),
            undoCopy: { nil },
            onProgress: { heard.add($0) }
        )

        #expect(report.matroskaRewrite == .success(.saved(undo: nil)))
        let progress = heard.all
        #expect(!progress.isEmpty)
        #expect(progress.allSatisfy { $0.currentItem == .local(path) && $0.totalItems == 1 })
        let last = try #require(progress.last)
        #expect(last.completedBytes == last.totalBytes)
        #expect(report.completedBytes == last.totalBytes)
        let kept = try FileAttributeIO.read(at: .local(path)).attributes.modificationDate
        #expect(abs(kept.timeIntervalSince(date)) < 0.000_001)
    }

    @Test("A rewrite stopped partway is a cancelled job, and the film is as it was")
    func stopped() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let original = FileManager.default.contents(atPath: path)
        let job = MatroskaRewriteJob(path: path, edited: try Self.tooLong(path), witness: nil)

        let report = MatroskaRewriteRunner.run(
            try operation(job, in: tree),
            undoCopy: { nil },
            isCancelled: { true }
        )

        #expect(report.wasCancelled)
        #expect(report.completedItems == 0)
        #expect(report.matroskaRewrite == .failure(.cancelled))
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tree.path("")) == ["film.mkv"])
    }

    @Test("A film written to after its Save is left alone")
    func changedMeanwhile() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let witness = ArchiveUndoWitness.current(ofFileAt: path)
        try tree.setModificationDate("film.mkv", to: Date(timeIntervalSince1970: 1_500_000_000))
        let original = FileManager.default.contents(atPath: path)
        let job = MatroskaRewriteJob(path: path, edited: try Self.tooLong(path), witness: witness)

        let report = MatroskaRewriteRunner.run(try operation(job, in: tree), undoCopy: { nil })

        #expect(report.matroskaRewrite == .failure(.changedSinceRead))
        #expect(!report.wasCancelled && report.completedItems == 0)
        #expect(FileManager.default.contents(atPath: path) == original)
    }

    // MARK: - Get Info's Save, film and attributes together

    /// What Get Info's Save does when the Video tab and the Modified date were both edited: the film
    /// first, then the panel's edits laid over the attributes read after it, all in one record.
    @Test(
        "A film edit and a Modified date saved together come back with one undo, and go again with one redo"
    )
    func filmAndDate() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        try tree.setModificationDate(
            "film.mkv",
            to: Date(timeIntervalSince1970: 1_700_000_000.123_456_789)
        )
        let original = try #require(FileManager.default.contents(atPath: path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        let read = try FileAttributeIO.read(at: .local(path)).attributes
        var working = read
        working.modificationDate = Date(timeIntervalSince1970: 1_400_000_000.987_654_321)
        working.permissions = POSIXPermissions(rawValue: 0o600)
        let panel = AttributeDiff(from: read, to: working)
        var edited = try Self.read(path)
        edited.title = "A made-up title"

        let film = MatroskaMetadataSave.saveInPlace(edited, toFileAt: path, expecting: stamp.witness)
        guard case let .success(.saved(filmStep?)) = film else {
            Issue.record("not saved: \(film)")
            return
        }
        let old = try FileAttributeIO.read(at: .local(path)).attributes
        let new = panel.applied(to: old)
        #expect(new.accessDate == old.accessDate, "an untouched field follows the file")
        try FileAttributeIO.apply(
            AttributeChangePlan(
                diff: AttributeDiff(from: old, to: new),
                current: old,
                actsOnLink: false
            ),
            to: .local(path)
        )
        let attributes = try #require(UndoRecord.attributeChange(
            at: .local(path),
            actsOnLink: false,
            from: old,
            to: new
        ))
        // A record's steps run in order, so the date the film write left comes back before the film's
        // own undo checks for it.
        let record = UndoRecord(label: .changeAttributes, steps: attributes.steps + [filmStep])
        let saved = try #require(FileManager.default.contents(atPath: path))

        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
        #expect(
            try FileAttributeIO.read(at: .local(path)).attributes.permissions == read.permissions
        )

        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(FileManager.default.contents(atPath: path) == saved)
        let again = try FileAttributeIO.read(at: .local(path)).attributes
        #expect(abs(again.modificationDate.timeIntervalSince(working.modificationDate)) < 0.000_001)
        #expect(again.permissions == working.permissions)
    }

    @Test("A stamp matches a file within two microseconds of its time and of its exact size")
    func stampTolerance() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try tree.writeFile("a.bin", contents: "abc")
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        func shifted(_ nanoseconds: Int64, size: Int64 = 0) -> FileStamp {
            let total = stamp.seconds * 1_000_000_000 + stamp.nanoseconds + nanoseconds
            return FileStamp(
                byteSize: stamp.byteSize + size,
                seconds: total / 1_000_000_000,
                nanoseconds: total % 1_000_000_000
            )
        }
        #expect(stamp.matchesFile(at: path))
        #expect(shifted(500).matchesFile(at: path))
        #expect(shifted(-1999).matchesFile(at: path))
        #expect(!shifted(2000).matchesFile(at: path))
        #expect(!shifted(-3000).matchesFile(at: path))
        #expect(!shifted(0, size: 1).matchesFile(at: path))
        #expect(!stamp.matchesFile(at: tree.path("missing")))
    }

    @Test("A diff laid over attributes sets the fields it changes and leaves the rest")
    func diffApplied() {
        let read = FileAttributes(
            permissions: POSIXPermissions(rawValue: 0o644),
            flags: [],
            ownerID: 501,
            groupID: 20,
            accessDate: Date(timeIntervalSince1970: 100),
            modificationDate: Date(timeIntervalSince1970: 200),
            creationDate: Date(timeIntervalSince1970: 50)
        )
        var working = read
        working.permissions = POSIXPermissions(rawValue: 0o600)
        working.creationDate = Date(timeIntervalSince1970: 10)
        var later = read
        later.modificationDate = Date(timeIntervalSince1970: 300)
        later.accessDate = Date(timeIntervalSince1970: 400)

        let laid = AttributeDiff(from: read, to: working).applied(to: later)

        #expect(laid.permissions == working.permissions)
        #expect(laid.creationDate == working.creationDate)
        #expect(laid.modificationDate == later.modificationDate)
        #expect(laid.accessDate == later.accessDate)
        #expect(laid.ownerID == 501 && laid.groupID == 20)
        #expect(AttributeDiff().applied(to: later) == later)
    }
}

/// Progress heard from the runner's `@Sendable` callback.
private final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var heard: [OperationProgress] = []

    func add(_ progress: OperationProgress) {
        lock.withLock { heard.append(progress) }
    }

    var all: [OperationProgress] {
        lock.withLock { heard }
    }
}
