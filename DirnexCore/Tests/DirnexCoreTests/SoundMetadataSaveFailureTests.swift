import Foundation
import Testing

@testable import DirnexCore

/// A song's save that does not land (PLAN.md §M46 ▸ Slice 6): a file changed since it was read, an edit
/// refused, a write that fails partway, and one that does not read back, each leaving the file as it was.
@Suite("Sound metadata save failures")
struct SoundMetadataSaveFailureTests {
    private typealias Sound = SoundEditFixture

    @Test("A file changed since it was read is not written, and a refusal writes nothing")
    func notWritten() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Sound.write(Sound.bytes("lavf-tagged.flac"), in: tree, name: "song.flac")
        let original = Sound.contents(path)
        let witness = ArchiveUndoWitness.current(ofFileAt: path)
        try tree.setModificationDate("song.flac", to: Date(timeIntervalSince1970: 1_600_000_000))
        let edited = try Sound.retitled(atPath: path, "New")
        #expect(
            SoundMetadataSave.save(edited, toFileAt: path, expecting: witness, undoCopy: nil) == .failure(
                .changedSinceRead
            )
        )
        #expect(Sound.contents(path) == original)

        var long = edited
        long.comment = String(repeating: "c", count: 70 * 1024)
        #expect(
            SoundMetadataSave.save(long, toFileAt: path, expecting: nil, undoCopy: nil) == .failure(
                .refused(.textTooLong)
            )
        )
        #expect(Sound.contents(path) == original)
    }

    @Test(
        "A write that fails partway leaves the bytes, the length and the time as they were, in place and whole"
    )
    func failsPartway() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        for (name, title) in [
            ("lavf-tagged.flac", "Short"),
            ("lame-vbr.mp3", "A Title Too Long For No Padding")
        ] {
            let path = try Sound.write(Sound.bytes(name), in: tree, name: name)
            let original = Sound.contents(path)
            let stamp = FileStamp.current(ofFileAt: path)
            let store = try Sound.store(in: tree)
            // The first write lands half its bytes, then the disk is full.
            let outcome = SoundMetadataSave.save(
                try Sound.retitled(atPath: path, title),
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
            #expect(outcome == .failure(.failed(.fromErrno(ENOSPC, path: .local(path)))), "\(name)")
            #expect(Sound.contents(path) == original, "\(name)")
            #expect(FileStamp.current(ofFileAt: path) == stamp, "\(name)")
            #expect(store.held().isEmpty, "\(name)")
            try FileManager.default.removeItem(atPath: tree.path("store"))
        }
    }

    @Test("A write that does not read back as the edit is taken back, in place and whole")
    func notReadBack() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        for (name, title) in [
            ("lavf-tagged.flac", "Changed Title"),
            ("lame-vbr.mp3", "Changed Title, Longer Than Before")
        ] {
            let path = try Sound.write(Sound.bytes(name), in: tree, name: name)
            let original = Sound.contents(path)
            let stamp = FileStamp.current(ofFileAt: path)
            // Every write lands, but the title comes out in other letters.
            let outcome = SoundMetadataSave.save(
                try Sound.retitled(atPath: path, title),
                toFileAt: path,
                expecting: nil,
                undoCopy: nil,
                writer: { descriptor, data, offset in
                    var data = data
                    if let range = data.range(of: Data("Changed".utf8)) {
                        data.replaceSubrange(range, with: Data("changed".utf8))
                    }
                    return FilePatchWrite.writeAll(descriptor, data, offset)
                }
            )
            #expect(outcome == .failure(.notReadBack), "\(name)")
            #expect(Sound.contents(path) == original, "\(name)")
            #expect(FileStamp.current(ofFileAt: path) == stamp, "\(name)")
        }
    }
}
