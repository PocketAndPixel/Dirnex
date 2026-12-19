import Foundation
import Testing

@testable import DirnexCore

/// A song's other tags saved into the file (PLAN.md §M46 ▸ Slice 14), through the save a title takes: read
/// back, undone and redone, and refused where the file changed.
@Suite("Sound other tags save")
struct SoundOtherTagsSaveTests {
    private typealias Sound = SoundEditFixture

    @Test(
        "Other tags alone are a save: read back, and ⌘Z and ⇧⌘Z give the bytes each way",
        arguments: [
            "lavf-tagged.flac",
            "lavf-cbr.mp3",
            "lame-vbr.mp3",
            "lavf-tagged.m4a",
            "lavf-faststart.m4a"
        ]
    )
    func roundTrip(fixture: String) throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes(fixture), in: tree, name: fixture)
        let original = try #require(Sound.contents(path))
        let store = try Sound.store(in: tree)
        let metadata = try Sound.metadata(original)

        var other = try #require(SoundMetadataSave.otherTags(fileAt: path))
        let before = other.original
        let row = other.addRow()
        other.setName("MOOD", at: row)
        other.setValue("Спокойное", at: row)
        let outcome = SoundMetadataSave.save(
            metadata,
            other: other,
            toFileAt: path,
            expecting: ArchiveUndoWitness.current(ofFileAt: path),
            undoCopy: .init(store: store, live: [])
        )
        guard case let .success(.saved(undo?)) = outcome else {
            Issue.record("not saved: \(outcome)")
            return
        }
        let saved = try #require(Sound.contents(path))
        let added = MediaTagEntry(name: "MOOD", value: "Спокойное")
        #expect(SoundMetadataSave.otherTags(fileAt: path)?.original == before + [added])
        #expect(try Sound.metadata(saved) == metadata)

        let record = UndoRecord(label: .changeAttributes, steps: [undo])
        #expect(UndoJournal.revert(record, using: LocalBackend()).succeeded)
        #expect(Sound.contents(path) == original)
        #expect(UndoJournal.revert(record.inverted, using: LocalBackend()).succeeded)
        #expect(Sound.contents(path) == saved)
    }

    @Test(
        "A name these tags cannot hold is refused with nothing written, and an untouched table saves nothing"
    )
    func refused() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        let original = try #require(Sound.contents(path))
        let metadata = try Sound.metadata(original)
        var other = try #require(SoundMetadataSave.otherTags(fileAt: path))
        #expect(
            SoundMetadataSave.save(
                metadata,
                other: other,
                toFileAt: path,
                expecting: nil,
                undoCopy: nil
            )
                == .success(.unchanged)
        )
        other.setName("TITLE", at: 0)
        #expect(
            SoundMetadataSave.save(
                metadata,
                other: other,
                toFileAt: path,
                expecting: nil,
                undoCopy: nil
            )
                == .failure(.refused(.unusualTagName))
        )
        #expect(Sound.contents(path) == original)
        let text = try Sound.write(Data("no song".utf8), in: tree, name: "note.mp3")
        #expect(SoundMetadataSave.otherTags(fileAt: text) == nil)
    }

    @Test("The read-back refuses a list other than the one planned")
    func readBack() throws {
        let data = try Sound.bytes("lavf-tagged.flac")
        var other = try Sound.otherTags(data)
        other.setValue("XX2", at: 0)
        let planned = try #require(try Sound.plan(Sound.metadata(data), other: other, data)).plan
        let saved = Sound.applied(planned.edit, to: data)
        func reads(_ list: [MediaTagEntry]?) throws -> Bool {
            var plan = planned
            plan.other = list
            return try Sound.song(data).readsAsPlanned(
                plan,
                chunkOffsets: nil,
                source: DataByteSource(saved)
            )
        }
        #expect(try reads([MediaTagEntry(name: "ISRC", value: "XX2")]))
        #expect(try !reads(nil), "the old value")
        #expect(try !reads([]))
    }
}
