import Foundation
import Testing

@testable import DirnexCore

/// A film's save that does not land, and an undo that must not (PLAN.md §M46 ▸ Slice 7): a file changed
/// since it was read or since the save, an edit refused, a kept copy gone, a write that fails partway, and
/// one that does not read back, each leaving the file as it was.
@Suite("MP4 film save failures")
struct MP4FilmSaveFailureTests {
    private typealias Film = MP4FilmFixture
    private typealias Sound = SoundEditFixture

    private let backend = LocalBackend()

    @Test("A file changed after the save is not undone, nor one whose kept copy is gone")
    func undoRefused() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Film.bytes("ungrouped.mp4"), in: tree, name: "film.mp4")
        let original = try #require(Sound.contents(path))
        let store = try Sound.store(in: tree)
        let outcome = MP4FilmSave.save(
            try Film.retitled(original, "Title"),
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome else {
            Issue.record("not saved: \(outcome)")
            return
        }
        let record = UndoRecord(label: .changeAttributes, steps: [undo])

        // Another app wrote the film since: the same size, a moment later.
        try tree.setModificationDate("film.mp4", to: Date().addingTimeInterval(60))
        let changed = try #require(Sound.contents(path))
        #expect(!UndoJournal.revert(record, using: backend).succeeded)
        #expect(Sound.contents(path) == changed)

        let stamp = try #require(FileStamp.current(ofFileAt: path))
        guard case let .restoreFileStretch(file, patches, stretch, _, restored) = undo else { return }
        let current = UndoStep.restoreFileStretch(
            file: file,
            patches: patches,
            stretch: stretch,
            expected: stamp,
            restored: restored
        )
        for kept in store.held() { try FileManager.default.removeItem(atPath: kept.path) }
        let report = UndoJournal.revert(
            UndoRecord(label: .changeAttributes, steps: [current]),
            using: backend
        )
        #expect(
            report.failures.map(\.error) == [
                .unsupported(.archiveUndoCopyUnavailable(archive: "film.mp4"))
            ]
        )
        #expect(Sound.contents(path) == changed)
    }

    @Test(
        "A file changed since it was read, or an edit refused, writes nothing; no store means no undo"
    )
    func notWritten() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Film.bytes("ungrouped.mp4"), in: tree, name: "film.mp4")
        let original = try #require(Sound.contents(path))
        let witness = ArchiveUndoWitness.current(ofFileAt: path)
        try tree.setModificationDate("film.mp4", to: Date(timeIntervalSince1970: 1_600_000_000))
        let edited = try Film.retitled(original, "Title")
        #expect(
            MP4FilmSave.save(edited, toFileAt: path, expecting: witness, undoCopy: nil) == .failure(
                .changedSinceRead
            )
        )
        #expect(Sound.contents(path) == original)

        let wrong = try Film.edited(original, track: 2) { $0.language = "?" }
        #expect(
            MP4FilmSave.save(wrong, toFileAt: path, expecting: nil, undoCopy: nil) == .failure(
                .refused(.notALanguage)
            )
        )
        #expect(Sound.contents(path) == original)

        #expect(
            try MP4FilmSave.save(
                Film.metadata(original),
                toFileAt: path,
                expecting: nil,
                undoCopy: nil
            ) == .success(.unchanged)
        )
        #expect(
            MP4FilmSave.save(edited, toFileAt: path, expecting: nil, undoCopy: nil) == .success(
                .saved(undo: nil)
            )
        )
        #expect(try Film.metadata(#require(Sound.contents(path))).title == "Title")
    }

    @Test(
        "A write that fails partway, or does not read back, leaves the bytes, the length and the time as they were"
    )
    func takenBack() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        for name in ["ungrouped.mp4", "lavf-hevc-hdr.mp4"] {
            let path = try Sound.write(Film.bytes(name), in: tree, name: name)
            let original = try #require(Sound.contents(path))
            let stamp = FileStamp.current(ofFileAt: path)
            let store = try Sound.store(in: tree)
            let edited = try Film.retitled(original, "A Title Long Enough To Move The Header")
            // The first write lands half its bytes, then the disk is full.
            let failed = MP4FilmSave.save(
                edited,
                toFileAt: path,
                expecting: nil,
                undoCopy: .init(store: store, live: []),
                writer: { descriptor, data, offset in
                    _ = FilePatchWrite.writeAll(
                        descriptor,
                        data.prefix(max(1, data.count / 2)),
                        offset
                    )
                    return ENOSPC
                }
            )
            #expect(failed == .failure(.failed(.fromErrno(ENOSPC, path: .local(path)))), "\(name)")
            #expect(Sound.contents(path) == original, "\(name)")
            #expect(FileStamp.current(ofFileAt: path) == stamp, "\(name)")
            #expect(store.held().isEmpty, "\(name)")

            // Every write lands, but the title comes out in other letters.
            let misread = MP4FilmSave.save(
                edited,
                toFileAt: path,
                expecting: nil,
                undoCopy: .init(store: store, live: []),
                writer: { descriptor, data, offset in
                    var data = data
                    if let range = data.range(of: Data("Long".utf8)) {
                        data.replaceSubrange(range, with: Data("long".utf8))
                    }
                    return FilePatchWrite.writeAll(descriptor, data, offset)
                }
            )
            #expect(misread == .failure(.notReadBack), "\(name)")
            #expect(Sound.contents(path) == original, "\(name)")
            #expect(FileStamp.current(ofFileAt: path) == stamp, "\(name)")
            #expect(store.held().isEmpty, "\(name)")
        }
    }
}
