import Foundation
import Testing

@testable import DirnexCore

/// An edit of a Matroska file's metadata planned and read back (PLAN.md §M46 ▸ Slice 4), on files in
/// mkvmerge's shape and Lavf's, the two the probe of 542 files found, and on captures of two real
/// mkvmerge files' heads.
@Suite("Matroska edit plan")
struct MatroskaEditPlanTests {
    /// The patches of `edited` against `fixture`, failing for any other plan.
    private func patches(_ edited: MatroskaMetadata, _ file: MatroskaFile) throws -> [FilePatch] {
        let plan = try MatroskaEditPlan(edited, for: file)
        guard case let .inPlace(patches) = plan else {
            Issue.record("expected an edit in place, got \(plan)")
            return []
        }
        return patches
    }

    /// `data` with the edit written, read again.
    private func applying(_ edited: MatroskaMetadata, to data: Data) throws -> (
        MatroskaFile,
        [FilePatch]
    ) {
        let file = try MatroskaFile(source: DataByteSource(data))
        let patches = try patches(edited, file)
        let written = data.patched(patches)
        #expect(written.count == data.count, "an edit in place keeps the file's length")
        let reread = try MatroskaFile(source: DataByteSource(written))
        #expect(MatroskaMetadata(reread).normalized == edited.normalized)
        #expect(
            MatroskaMetadataSave.readsAsEdited(reread, edited: edited, original: file, inPlace: true)
        )
        return (reread, patches)
    }

    // MARK: - Fitting in place

    @Test("A track's new name goes into the Void after Tracks, and nothing before Tracks is written")
    func nameIntoVoid() throws {
        let fixture = MatroskaEditFixture()
        let file = try fixture.file()
        var edited = MatroskaMetadata(file)
        edited.tracks[0].name = "Main feature, made up"
        let (reread, patches) = try applying(edited, to: fixture.data)
        let tracksOffset = try #require(
            try MatroskaHeadLayout.read(file).items.first { $0.id == MatroskaHeadEdit.tracksID }?.offset
        )
        #expect(patches.allSatisfy { $0.offset >= tracksOffset })
        #expect(patches.allSatisfy { $0.offset < file.firstClusterOffset ?? 0 })
        #expect(reread.track(number: 1)?.name == "Main feature, made up")
        #expect(reread.track(number: 2)?.name == "Made-up dub", "the other tracks as they were")
    }

    @Test("A longer title pushes Tracks on, and the SeekHead is written with its new place")
    func longerTitle() throws {
        let fixture = MatroskaEditFixture()
        let file = try fixture.file()
        var edited = MatroskaMetadata(file)
        edited.title = "A Made-Up Film: The Longer Cut"
        let (reread, _) = try applying(edited, to: fixture.data)
        #expect(reread.info.title == "A Made-Up Film: The Longer Cut")
        // The reader finds Tracks by walking; the SeekHead has to agree with it.
        let layout = try MatroskaHeadLayout.read(reread)
        let seekHead = try #require(layout.seekHeads.values.first)
        let named = MatroskaHeadLayout.seekEntries(
            seekHead,
            segmentDataOffset: reread.segmentDataOffset
        )
        var reader = EBMLReader(source: reread.source)
        for (id, position) in named {
            #expect(
                try reader.element(at: position)?.id == id,
                "the SeekHead names \(String(id, radix: 16)) where it lies"
            )
        }
    }

    @Test("Removing the title shrinks Info and leaves room behind it")
    func removedTitle() throws {
        let fixture = MatroskaEditFixture()
        var edited = try MatroskaMetadata(fixture.file())
        edited.title = ""
        let (reread, _) = try applying(edited, to: fixture.data)
        #expect(reread.info.title == nil)
        #expect(reread.info.durationSeconds == 3)
    }

    @Test("Each language is written in the spellings its track uses")
    func languages() throws {
        let fixture = MatroskaEditFixture()
        let file = try fixture.file()
        var edited = MatroskaMetadata(file)
        #expect(edited.tracks.map(\.language) == ["en", "ru", "de"])
        edited.tracks[0].language = "uk"
        edited.tracks[1].language = "en"
        edited.tracks[2].language = "fr-CA"
        let (reread, patches) = try applying(edited, to: fixture.data)
        #expect(reread.tracks.map(\.language) == ["uk", "en", "fr-CA"])
        let written = fixture.data.patched(patches)
        let layout = try MatroskaHeadLayout.read(MatroskaFile(source: DataByteSource(written)))
        let index = try #require(layout.index(of: MatroskaHeadEdit.tracksID))
        let tracks = try layout.node(
            at: index,
            opening: [MatroskaHeadEdit.tracksID, MatroskaHeadEdit.trackEntryID]
        )
        func spellings(_ number: UInt64) -> [String?] {
            let entry = tracks.children.first { $0.unsigned(MatroskaHeadEdit.trackNumberID) == number }
            return [MatroskaHeadEdit.languageID, MatroskaHeadEdit.languageBCP47ID].map { id in
                entry?.childData(id).flatMap { String(bytes: $0, encoding: .utf8) }
            }
        }
        #expect(
            spellings(1) == ["ukr", "uk"],
            "BCP 47 alone gains the code for a language not English"
        )
        #expect(spellings(2) == ["eng", "en"], "both are kept both")
        #expect(spellings(3) == ["fre", "fr-CA"], "the old code alone cannot say Canadian French")
    }

    @Test("Flags: one left out is added only when it differs from its default")
    func flags() throws {
        let fixture = MatroskaEditFixture()
        var edited = try MatroskaMetadata(fixture.file())
        #expect(edited.tracks.map(\.isDefault) == [true, false, true])
        edited.tracks[0].isDefault = false
        edited.tracks[1].isDefault = true
        edited.tracks[2].isForced = false
        edited.tracks[2].isHearingImpaired = true
        edited.tracks[1].isCommentary = true
        let (reread, _) = try applying(edited, to: fixture.data)
        #expect(reread.tracks.map(\.isDefault) == [false, true, true])
        #expect(reread.tracks.map(\.isForced) == [false, false, false])
        #expect(reread.tracks.map(\.isHearingImpaired) == [false, false, true])
        #expect(reread.tracks.map(\.isCommentary) == [false, true, false])
    }

    @Test("An edit undone by its patches' inverse gives back the file's bytes")
    func inverse() throws {
        let fixture = MatroskaEditFixture()
        var edited = try MatroskaMetadata(fixture.file())
        edited.title = "Another made-up title, rather longer than the first"
        edited.tracks[2].name = "Signs"
        let (_, patches) = try applying(edited, to: fixture.data)
        #expect(fixture.data.patched(patches).patched(patches.inverse) == fixture.data)
    }

    @Test("Nothing changed, or changed back, plans nothing")
    func unchanged() throws {
        let file = try MatroskaEditFixture().file()
        #expect(try MatroskaEditPlan(MatroskaMetadata(file), for: file) == .unchanged)
        var edited = MatroskaMetadata(file)
        edited.tracks[1].name = ""
        edited.tracks[1].name = "Made-up dub"
        #expect(try MatroskaEditPlan(edited, for: file) == .unchanged)
    }

    @Test("An edit that leaves one byte of room widens a size, as no Void is one byte long")
    func oneByteLeft() throws {
        // The Void after Tracks, 60 bytes, is the head's only room. A name of n letters is an element of
        // n + 3 bytes, so 56 letters leave exactly one byte, which only a wider size can take up.
        let fixture = MatroskaEditFixture(voidAfterSeekHead: 0, voidAfterChapters: 0)
        let file = try fixture.file()
        for letters in 54...57 {
            var edited = MatroskaMetadata(file)
            edited.tracks[0].name = String(repeating: "n", count: letters)
            let plan = try MatroskaEditPlan(edited, for: file)
            guard case let .inPlace(patches) = plan else {
                Issue.record("\(letters) letters: \(plan)")
                continue
            }
            let reread = try MatroskaFile(source: DataByteSource(fixture.data.patched(patches)))
            #expect(reread.track(number: 1)?.name?.count == letters)
            #expect(reread.firstClusterOffset == file.firstClusterOffset)
        }
        var edited = MatroskaMetadata(file)
        edited.tracks[0].name = String(repeating: "n", count: 58)
        #expect(try MatroskaEditPlan(edited, for: file).rewritesFile, "one byte past the room")
    }

    @Test(
        "Past the Void after Tracks, everything before it is packed into the Void after the SeekHead"
    )
    func packed() throws {
        let fixture = MatroskaEditFixture(
            voidAfterSeekHead: 200,
            voidAfterTracks: 0,
            voidAfterChapters: 0
        )
        var edited = try MatroskaMetadata(fixture.file())
        edited.tracks[1].name = String(repeating: "x", count: 150)
        let (reread, _) = try applying(edited, to: fixture.data)
        #expect(reread.track(number: 2)?.name?.count == 150)
    }

    @Test("An edit larger than all the room in the head is a rewrite")
    func rewrite() throws {
        let fixture = MatroskaEditFixture()
        var edited = try MatroskaMetadata(fixture.file())
        edited.title = String(repeating: "t", count: 400)
        #expect(try MatroskaEditPlan(edited, for: fixture.file()).rewritesFile)
    }

    @Test("An edit naming a track the file lacks is refused")
    func tracksDiffer() throws {
        let file = try MatroskaEditFixture().file()
        var edited = MatroskaMetadata(file)
        edited.tracks.removeLast()
        #expect(throws: MatroskaEditRefusal.tracksDiffer) { try MatroskaEditPlan(edited, for: file) }
    }
}

// MARK: - Checksums

extension MatroskaEditPlanTests {
    @Test("A CRC-32 first in Tracks is worked out again over the edited tracks")
    func checksummed() throws {
        let fixture = MatroskaEditFixture(tracksChecksum: 0)
        #expect(
            try Self.checksums(in: fixture.data) == [MatroskaHeadEdit.tracksID: true],
            "the fixture's own sum"
        )
        var edited = try MatroskaMetadata(fixture.file())
        edited.tracks[0].name = "Main feature, made up"
        edited.tracks[2].language = "fr"
        let (_, patches) = try applying(edited, to: fixture.data)
        #expect(
            try Self.checksums(in: fixture.data.patched(patches)) == [
                MatroskaHeadEdit.tracksID: true
            ]
        )
    }

    @Test("A CRC-32 anywhere but first in Tracks refuses the edit")
    func checksumMisplaced() throws {
        let fixture = MatroskaEditFixture(tracksChecksum: 1)
        var edited = try MatroskaMetadata(fixture.file())
        edited.tracks[0].name = "x"
        #expect(throws: MatroskaEditRefusal.checksummed) { try MatroskaEditPlan(
            edited,
            for: fixture.file()
        ) }
    }

    /// Each level-one element in `data` that opens with a `CRC-32`, and whether every one with that ID
    /// holds the sum of what follows the `CRC-32` in it.
    static func checksums(in data: Data) throws -> [UInt32: Bool] {
        let file = try MatroskaFile(source: DataByteSource(data))
        var reader = EBMLReader(source: file.source)
        let segment = try #require(try reader.element(at: file.segmentOffset))
        var found: [UInt32: Bool] = [:]
        for element in try reader.children(of: segment) where element.id != EBMLEncoding.voidID {
            guard let crc = try reader.children(of: element).first, crc.id == EBMLEncoding.crc32ID,
                  let end = element.end, let crcEnd = crc.end
            else { continue }
            let stored = try reader.data(of: crc, limit: 4)
            let sum = try CRC32.checksum(of: file.source.read(at: crcEnd, count: Int(end - crcEnd)))
            let holds = Array(stored) == (0..<4).map { UInt8(
                truncatingIfNeeded: sum >> (8 * UInt32($0))
            ) }
            found[element.id] = (found[element.id] ?? true) && holds
        }
        return found
    }

    // MARK: - Real files

    @Test(
        "FFmpeg's layout: Tags after Tracks, so a longer title packs the head into the Void before Info"
    )
    func lavf() throws {
        let url = try #require(Bundle.module.url(
            forResource: "lavf-hevc-hdr.mkv", withExtension: nil, subdirectory: "Fixtures/Matroska"
        ))
        let data = try Data(contentsOf: url)
        let file = try MatroskaFile(source: DataByteSource(data))
        // FFmpeg opens SeekHead, Tags, Info, Tracks, Cues and each cluster with a CRC-32.
        let sums = try Self.checksums(in: data)
        #expect(
            sums.keys.sorted() == [
                0x114D9B74,
                0x1254C367,
                0x1549A966,
                0x1654AE6B,
                0x1C53BB6B,
                0x1F43B675
            ]
        )
        #expect(sums.values.allSatisfy { $0 }, "the fixture's own sums")
        var edited = MatroskaMetadata(file)
        edited.title = (edited.title ?? "") + " (made-up director's cut)"
        edited.tracks[1].language = "ru"
        edited.tracks[2].name = "Stereo"
        let (reread, patches) = try applying(edited, to: data)
        #expect(reread.info.title == edited.title)
        #expect(
            try reread.trackStatistics() == file.trackStatistics(),
            "Tags, moved back, still found"
        )
        #expect(try Self.checksums(in: data.patched(patches)) == sums, "every sum worked out again")

        // The Void before Info is 92 bytes: more than that is a rewrite, written and read back here.
        edited.title = String(repeating: "t", count: 200)
        guard case let .rewrite(rewrite) = try MatroskaEditPlan(edited, for: file) else {
            Issue.record("expected a rewrite")
            return
        }
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = tree.path("rewritten.mkv")
        try rewrite.write(from: file.source, toFileAt: path)
        #expect(
            MatroskaMetadataSave.rewrittenFile(
                at: path,
                readsAs: edited,
                original: file,
                rewrite: rewrite
            )
        )
        #expect(try Self.checksums(in: Data(contentsOf: URL(fileURLWithPath: path))) == sums)
    }

    @Test("Captures of mkvmerge 6 and 88: an edit in place, read back through the capture")
    func mkvmerge() throws {
        for name in ["mkvmerge6.mkv", "mkvmerge88.mkv"] {
            let source = try SparseCaptureSource(fixture: name)
            let file = try MatroskaFile(source: source)
            var edited = MatroskaMetadata(file)
            edited.title = "A made-up episode"
            edited.tracks[1].name = "A made-up dub"
            edited.tracks[1].language = "uk"
            edited.tracks[edited.tracks.count - 1].isForced.toggle()
            let plan = try MatroskaEditPlan(edited, for: file)
            guard case let .inPlace(patches) = plan else {
                Issue.record("\(name): \(plan)")
                continue
            }
            #expect(patches.byteCount < 4096, "\(name): \(patches.byteCount) bytes written")
            let reread = try MatroskaFile(source: PatchedByteSource(base: source, patches: patches))
            #expect(MatroskaMetadata(reread).normalized == edited.normalized, "\(name)")
            // The captures hold the heads alone, not the cues at the end; the read-back finds the cues
            // where they were by their offset.
            #expect(
                MatroskaMetadataSave.readsAsEdited(
                    reread,
                    edited: edited,
                    original: file,
                    inPlace: true
                )
            )
            #expect(reread.cuesOffset == file.cuesOffset)
        }
    }
}
