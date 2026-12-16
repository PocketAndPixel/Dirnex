import Foundation
import Testing

@testable import DirnexCore

/// A Matroska film's metadata saved into the file (PLAN.md §M46 ▸ Slice 4): in place with its undo and
/// redo, its refusals, a write that fails partway, and the rewrite for an edit the head has no room for.
@Suite("Matroska metadata save")
struct MatroskaMetadataSaveTests {
    private typealias Fixture = SavedFileFixture

    private let backend = LocalBackend()

    private static func write(_ data: Data, in tree: TempTree, name: String = "film.mkv") throws -> String {
        let path = tree.path(name)
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private static func read(_ path: String) throws -> MatroskaFile {
        try MatroskaFile(source: FileByteSource(url: URL(fileURLWithPath: path)))
    }

    private static func bytes(_ path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    private static func edited(_ path: String) throws -> MatroskaMetadata {
        var edited = try MatroskaMetadata(read(path))
        edited.title = "A longer made-up title for the film"
        edited.tracks[2].name = "Signs and songs"
        edited.tracks[2].language = "en"
        return edited
    }

    // MARK: - In place

    @Test(
        "Saved in place: the file reads as edited, keeps its inode and attributes, and its date moves"
    )
    func inPlace() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        try Fixture.dress(path)
        try tree.setModificationDate("film.mkv", to: Date(timeIntervalSince1970: 1_700_000_000.25))
        let before = try Fixture.look(path)
        let original = try #require(Self.bytes(path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        let edited = try Self.edited(path)

        let outcome = MatroskaMetadataSave.saveInPlace(
            edited,
            toFileAt: path,
            expecting: stamp.witness
        )
        guard case let .success(.saved(undo)) = outcome, let undo else {
            Issue.record("not saved: \(outcome)")
            return
        }
        #expect(try MatroskaMetadata(Self.read(path)).normalized == edited.normalized)
        #expect(try Fixture.look(path) == before)
        #expect(FileStamp.current(ofFileAt: path)?.seconds != stamp.seconds, "the date moves")

        // Undo gives back every byte and the old time; redo the edit and its time.
        let saved = try #require(Self.bytes(path))
        let savedStamp = try #require(FileStamp.current(ofFileAt: path))
        // Through JSON first, as the journal keeps it across a relaunch.
        let written = try JSONEncoder().encode(UndoRecord(label: .changeAttributes, steps: [undo]))
        let record = try JSONDecoder().decode(UndoRecord.self, from: written)
        #expect(record.steps == [undo])
        #expect(written.count < 4096, "\(written.count) bytes in the journal")
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(Self.bytes(path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(Self.bytes(path) == saved)
        #expect(FileStamp.current(ofFileAt: path) == savedStamp)
        #expect(try Fixture.look(path) == before)
    }

    @Test("A file changed since it was read is not written, and an undo after a change is refused")
    func changedSinceRead() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        try tree.setModificationDate("film.mkv", to: Date(timeIntervalSince1970: 1_600_000_000))
        let original = Self.bytes(path)
        let outcome = MatroskaMetadataSave.saveInPlace(
            try Self.edited(path),
            toFileAt: path,
            expecting: stamp.witness
        )
        #expect(outcome == .failure(.changedSinceRead))
        #expect(Self.bytes(path) == original)

        let saved = MatroskaMetadataSave.saveInPlace(
            try Self.edited(path),
            toFileAt: path,
            expecting: nil
        )
        guard case let .success(.saved(undo?)) = saved else {
            Issue.record("not saved: \(saved)")
            return
        }
        try tree.setModificationDate("film.mkv", to: Date(timeIntervalSince1970: 1_650_000_000))
        let report = UndoJournal.revert(
            UndoRecord(label: .changeAttributes, steps: [undo]),
            using: backend
        )
        #expect(
            report.failures.map(\.error) == [
                .unsupported(.archiveChangedSinceRewrite(archive: "film.mkv"))
            ]
        )
    }

    @Test("A write that fails partway leaves the file's bytes and time as they were")
    func failsPartway() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        let original = Self.bytes(path)
        let stamp = FileStamp.current(ofFileAt: path)
        // A title and a far track name make two patches; the second write fails.
        var edited = try Self.edited(path)
        edited.tracks[0].name = String(repeating: "v", count: 30)
        let calls = Counter()
        let outcome = MatroskaMetadataSave.saveInPlace(edited, toFileAt: path, expecting: nil) { handle, data, offset in
            guard calls.next() == 0 else {
                _ = FilePatchWrite.writeAll(handle, data.prefix(3), offset)
                return ENOSPC
            }
            return FilePatchWrite.writeAll(handle, data, offset)
        }
        #expect(outcome == .failure(.failed(.fromErrno(ENOSPC, path: .local(path)))))
        #expect(Self.bytes(path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
    }

    @Test("A write that does not read back as the edit is taken back, and Save says so")
    func notReadBack() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        let original = Self.bytes(path)
        let stamp = FileStamp.current(ofFileAt: path)
        // Every write lands, but the title's text comes out in other letters.
        let outcome = MatroskaMetadataSave.saveInPlace(
            try Self.edited(path),
            toFileAt: path,
            expecting: nil
        ) { descriptor, data, offset in
            var data = data
            if let range = data.range(of: Data("longer".utf8)) {
                data.replaceSubrange(range, with: Data("LONGER".utf8))
            }
            return FilePatchWrite.writeAll(descriptor, data, offset)
        }
        #expect(outcome == .failure(.notReadBack))
        #expect(Self.bytes(path) == original)
        #expect(FileStamp.current(ofFileAt: path) == stamp)
    }

    @Test("An edit with no room is not written: Save is told it needs a rewrite")
    func needsRewrite() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        let original = Self.bytes(path)
        var edited = try MatroskaMetadata(Self.read(path))
        edited.title = String(repeating: "t", count: 500)
        #expect(
            MatroskaMetadataSave.saveInPlace(edited, toFileAt: path, expecting: nil) == .success(
                .needsRewrite
            )
        )
        #expect(Self.bytes(path) == original)
    }

    // MARK: - Rewritten

    @Test(
        "Rewritten: every frame and cue kept, the title in, the attributes kept, and undone by the store's copy"
    )
    func rewrite() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let fixture = MatroskaEditFixture(clusterCount: 6, secondSeekHead: true)
        let path = try Self.write(fixture.data, in: tree)
        try Fixture.dress(path)
        let before = try Fixture.look(path)
        let original = try #require(Self.bytes(path))
        let old = try Self.read(path)
        var edited = MatroskaMetadata(old)
        edited.title = String(repeating: "A made-up title. ", count: 30)
        edited.tracks[1].name = String(repeating: "dub ", count: 40)

        try tree.makeDir("store")
        let store = ArchiveUndoStore(root: URL(fileURLWithPath: tree.path("store")))
        var reports: [UInt64] = []
        let outcome = MatroskaMetadataSave.rewrite(
            edited,
            fileAt: path,
            expecting: FileStamp.current(ofFileAt: path)?.witness,
            undoCopy: { .init(store: store, live: []) },
            progress: { written, total in
                reports.append(written)
                #expect(written <= total)
                return true
            }
        )
        guard case let .success(.saved(undo?)) = outcome else {
            Issue.record("not rewritten: \(outcome)")
            return
        }
        #expect(!reports.isEmpty)
        let new = try Self.read(path)
        #expect(MatroskaMetadata(new).normalized == edited.normalized)
        #expect(try new.trackStatistics() == old.trackStatistics())
        // Every cluster read through the new cues, frame for frame.
        let oldCues = try old.cues()
        let newCues = try new.cues()
        #expect(newCues.map(\.time) == oldCues.map(\.time))
        for (oldCue, newCue) in zip(oldCues, newCues) {
            let oldCluster = try #require(try old.cluster(from: oldCue.positions[0].clusterOffset))
            let newCluster = try #require(try new.cluster(from: newCue.positions[0].clusterOffset))
            #expect(
                try newCluster.blocks.map { try new.frame(0, of: $0) } == oldCluster.blocks.map { try old.frame(
                    0,
                    of: $0
                ) }
            )
        }
        let look = try Fixture.look(path)
        #expect(look.attributes == before.attributes)
        #expect(look.mode == before.mode && look.accessControl == before.accessControl)

        // The next edit fits in the room the rewrite left.
        var next = MatroskaMetadata(new)
        next.tracks[0].name = String(repeating: "n", count: 1000)
        #expect(try !MatroskaEditPlan(next, for: new).rewritesFile)

        let record = UndoRecord(label: .changeAttributes, steps: [undo])
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(Self.bytes(path) == original)
        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(try MatroskaMetadata(Self.read(path)).normalized == edited.normalized)
    }

    @Test("A rewrite stopped partway leaves the file and its folder as they were")
    func rewriteCancelled() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.write(MatroskaEditFixture().data, in: tree)
        let original = Self.bytes(path)
        var edited = try MatroskaMetadata(Self.read(path))
        edited.title = String(repeating: "t", count: 500)
        let outcome = MatroskaMetadataSave.rewrite(
            edited,
            fileAt: path,
            expecting: nil,
            undoCopy: { nil },
            progress: { _, _ in false }
        )
        #expect(outcome == .failure(.cancelled))
        #expect(Self.bytes(path) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tree.root.path) == ["film.mkv"])
    }

    @Test("A file whose clusters record their positions is not rewritten")
    func clusterPositions() throws {
        let file = try MatroskaEditFixture(clusterPositions: true).file()
        var edited = MatroskaMetadata(file)
        edited.title = String(repeating: "t", count: 500)
        #expect(throws: MatroskaEditRefusal.clusterPositions) { try MatroskaEditPlan(
            edited,
            for: file
        ) }
    }
}

/// A count shared with a `@Sendable` writer.
private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.withLock {
            defer { value += 1 }
            return value
        }
    }
}
