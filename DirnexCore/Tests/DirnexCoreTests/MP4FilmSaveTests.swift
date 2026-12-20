import Foundation
import Testing

@testable import DirnexCore

/// A film's metadata saved into its MP4 or MOV (PLAN.md §M46 ▸ Slice 7): in place, its inode and
/// everything on it kept, read back, undone from the journal or from the stretch the store keeps, and given
/// its old bytes back when anything goes wrong.
@Suite("MP4 film save")
struct MP4FilmSaveTests {
    private typealias Film = MP4FilmFixture
    private typealias Fixture = SavedFileFixture
    private typealias Sound = SoundEditFixture

    private let backend = LocalBackend()

    /// Undoes `undo` through the journal's own encoding, then redoes it, checking the file each way.
    private func undoAndRedo(_ undo: UndoStep, path: String, original: Data, saved: Data) throws {
        let written = try JSONEncoder().encode(UndoRecord(label: .changeAttributes, steps: [undo]))
        let record = try JSONDecoder().decode(UndoRecord.self, from: written)
        #expect(record.steps == [undo])
        #expect(UndoJournal.revert(record, using: backend).succeeded)
        #expect(Sound.contents(path) == original)
        #expect(UndoJournal.revert(record.inverted, using: backend).succeeded)
        #expect(Sound.contents(path) == saved)
    }

    @Test("Patches in place: inode and attributes kept, the date moved, ⌘Z and ⇧⌘Z from the journal")
    func inPlace() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Film.bytes("ungrouped.mp4"), in: tree, name: "film.mp4")
        try Fixture.dress(path)
        try tree.setModificationDate("film.mp4", to: Date(timeIntervalSince1970: 1_700_000_000.25))
        let before = try Fixture.look(path)
        let original = try #require(Sound.contents(path))
        let stamp = try #require(FileStamp.current(ofFileAt: path))
        let store = try Sound.store(in: tree)

        let edited = try Film.edited(original, track: 3) {
            $0.isEnabled = false
            $0.language = "uk"
        }
        let outcome = MP4FilmSave.save(
            edited,
            toFileAt: path,
            expecting: stamp.witness,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome, case .restorePatchedFile = undo else {
            Issue.record("not saved as patches: \(outcome)")
            return
        }
        let saved = try #require(Sound.contents(path))
        #expect(saved.count == original.count)
        #expect(
            try Film.metadata(saved).track(id: 3) == .init(
                id: 3,
                name: "VO",
                language: "uk",
                isEnabled: false
            )
        )
        #expect(try Fixture.look(path) == before)
        #expect(FileStamp.current(ofFileAt: path)?.seconds != stamp.seconds, "the date moves")
        #expect(store.held().isEmpty, "a journaled edit keeps nothing")
        try undoAndRedo(undo, path: path, original: original, saved: saved)
        #expect(try Fixture.look(path) == before)
    }

    @Test("A moov last written again: both sides of the stretch kept, ⌘Z cuts the file back")
    func atEnd() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Film.bytes("ungrouped.mp4"), in: tree, name: "film.mp4")
        try Fixture.dress(path)
        let before = try Fixture.look(path)
        let original = try #require(Sound.contents(path))
        let store = try Sound.store(in: tree)

        var edited = try Film.metadata(original)
        edited.title = "A Film With A Title"
        edited.tracks[1].name = "Дубляж"
        let outcome = MP4FilmSave.save(
            edited,
            toFileAt: path,
            expecting: ArchiveUndoWitness.current(ofFileAt: path),
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome,
              case let .restoreFileStretch(_, patches, stretch, _, _) = undo
        else {
            Issue.record("not saved as a stretch: \(outcome)")
            return
        }
        #expect(patches.isEmpty)
        #expect(stretch.incoming != nil && stretch.outgoing != nil)
        let record = UndoRecord(label: .changeAttributes, steps: [undo])
        #expect(
            Set(store.held().map(\.path)) == record.archiveSnapshotPaths,
            "the store holds what the step names"
        )
        let saved = try #require(Sound.contents(path))
        #expect(saved.count > original.count)
        #expect(try Film.metadata(saved).title == "A Film With A Title")
        #expect(try Fixture.look(path) == before)
        try undoAndRedo(undo, path: path, original: original, saved: saved)
        #expect(try Fixture.look(path) == before)
    }

    @Test(
        "A moov first moved to the end: the new one kept, ⌘Z gives the old its type back and cuts the new"
    )
    func moved() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Film.bytes("lavf-hevc-hdr.mp4"), in: tree, name: "film.mp4")
        let original = try #require(Sound.contents(path))
        let store = try Sound.store(in: tree)

        let outcome = MP4FilmSave.save(
            try Film.retitled(original, "Test Pattern, Much Longer"),
            toFileAt: path,
            expecting: nil,
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome,
              case let .restoreFileStretch(_, patches, stretch, _, _) = undo
        else {
            Issue.record("not saved as a stretch: \(outcome)")
            return
        }
        #expect(
            patches.map(\.replacement) == [Data("moov".utf8)],
            "undo gives the old header its type back"
        )
        #expect(stretch.incoming == nil, "undo writes nothing after the old end")
        #expect(stretch.offset == UInt64(original.count))
        #expect(store.held().count == 1)
        let saved = try #require(Sound.contents(path))
        #expect(Film.layout(saved) == ["ftyp", "free", "free", "mdat", "moov"])
        try undoAndRedo(undo, path: path, original: original, saved: saved)
    }
}
