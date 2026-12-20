import Foundation
import Testing

@testable import DirnexCore

/// A FLAC file's tags written into its comment block (PLAN.md §M46 ▸ Slice 6), planned in memory and read
/// back by the core's reader: into the padding where it takes the edit, the picture after the comments
/// moved with them, and the whole file past it.
@Suite("FLAC metadata write")
struct FLACMetadataWriteTests {
    private typealias Fixture = SoundEditFixture

    @Test("An edit goes into the padding: each entry in its place, its spelling and n/m form kept")
    func intoPadding() throws {
        let data = try Fixture.bytes("lavf-tagged.flac")
        var edited = try Fixture.metadata(data)
        edited.title = "Четвёртый трек"
        edited.trackNumber = 4
        edited.comment = "A new comment"
        let (saved, plan) = try Fixture.saved(edited, data)

        #expect(plan.edit.keepsLength, "the padding takes the difference")
        #expect(saved.count == data.count)
        #expect(
            plan.edit.patches.byteCount < 400,
            "only the comment block and the padding's size change"
        )
        #expect(try Fixture.comments(saved) == [
            "title=Четвёртый трек",
            "artist=The Example Ensemble",
            "album=Example Album",
            "ALBUMARTIST=Various Examples",
            "date=2024-05-17",
            "genre=Chamber Music",
            "composer=A. Composer",
            "DESCRIPTION=A new comment",
            "copyright=2024 Example Records",
            "TRACKNUMBER=4/12",
            "DISCNUMBER=1/2",
            "ISRC=XX0000000001"
        ])
        let (blocks, audio) = Fixture.flacBlocks(saved)
        #expect(blocks.map(\.type) == [0, 6, 4, 1])
        #expect(saved[audio...] == data[Fixture.flacBlocks(data).audio...])
        let tags = try Fixture.tags(saved)
        #expect(SoundMetadata(tags) == edited)
        #expect(tags.copyright == "2024 Example Records")
        #expect(tags.other == [MediaTagEntry(name: "ISRC", value: "XX0000000001")])
    }

    @Test(
        "A file that writes its names in lower case gets new ones so, and a zero-padded number keeps its width"
    )
    func spelling() throws {
        let data = Fixture.mintedFLAC(
            ["title=A", "tracknumber=03", "tracktotal=12", "date=2005"],
            padding: 1024
        )
        var edited = try Fixture.metadata(data)
        edited.trackNumber = 4
        edited.trackCount = 13
        edited.album = "B"
        edited.genre = "Rock"
        let (saved, _) = try Fixture.saved(edited, data)
        #expect(try Fixture.comments(saved) == [
            "title=A", "tracknumber=04", "tracktotal=13", "date=2005", "album=B", "genre=Rock"
        ])
    }

    @Test(
        "Upper case where any name is, a lone count written alone, and a cleared field's entries gone"
    )
    func upperCase() throws {
        let data = Fixture.mintedFLAC(["TITLE=A", "Artist=B", "TRACKNUMBER=3"], padding: 1024)
        var edited = try Fixture.metadata(data)
        edited.artist = nil
        edited.trackNumber = nil
        edited.trackCount = 9
        edited.composer = "C"
        let (saved, _) = try Fixture.saved(edited, data)
        #expect(try Fixture.comments(saved) == ["TITLE=A", "TRACKTOTAL=9", "COMPOSER=C"])
    }

    @Test(
        "A spelling that only repeated the field goes with it; one listed apart stays, unless the field is emptied"
    )
    func spellings() throws {
        let repeated = Fixture.mintedFLAC(["DATE=2005", "YEAR=2005"], padding: 1024)
        var edited = try Fixture.metadata(repeated)
        edited.date = "2006"
        #expect(try Fixture.comments(Fixture.saved(edited, repeated).data) == ["DATE=2006"])

        let apart = Fixture.mintedFLAC(["DATE=2005", "YEAR=1999"], padding: 1024)
        #expect(try Fixture.tags(apart).other == [MediaTagEntry(name: "YEAR", value: "1999")])
        edited = try Fixture.metadata(apart)
        edited.date = "2006"
        let kept = try Fixture.saved(edited, apart).data
        #expect(try Fixture.comments(kept) == ["DATE=2006", "YEAR=1999"])
        #expect(try Fixture.tags(kept).other == [MediaTagEntry(name: "YEAR", value: "1999")])

        // Left in place, YEAR would fill the date the person emptied.
        edited.date = nil
        let emptied = try Fixture.saved(edited, apart).data
        #expect(try Fixture.comments(emptied).isEmpty)
        #expect(try Fixture.tags(emptied).date == nil)
    }

    @Test(
        "Only YEAR: the edit keeps its name, and a field the reader took from a later spelling stays so"
    )
    func laterSpelling() throws {
        let data = Fixture.mintedFLAC(
            ["YEAR=1999", "DESCRIPTION=old", "Album Artist=X"],
            padding: 1024
        )
        var edited = try Fixture.metadata(data)
        edited.date = "2000"
        edited.comment = "new"
        edited.albumArtist = "Y"
        let (saved, _) = try Fixture.saved(edited, data)
        #expect(try Fixture.comments(saved) == ["YEAR=2000", "DESCRIPTION=new", "Album Artist=Y"])
    }

    @Test("A picture after the comments moves with them, and the padding gives up what they took")
    func pictureMoves() throws {
        let data = try Fixture.reorderedFLAC([0, 4, 6, 1])
        var edited = try Fixture.metadata(data)
        edited.comment = String(repeating: "longer ", count: 40)
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(plan.edit.keepsLength)
        #expect(plan.edit.patches.byteCount <= SoundMetadataSave.journalLimit)
        let before = Fixture.flacBlocks(data).blocks
        let after = Fixture.flacBlocks(saved).blocks
        #expect(after.map(\.type) == [0, 4, 6, 1])
        #expect(after[2].body == before[2].body, "the picture's block byte for byte")
        #expect(
            after[1].body.count - before[1].body.count == before[3].body.count - after[3].body.count
        )
    }

    @Test(
        "An edit past the padding writes the blocks again with 8 KiB of padding, and the frames move"
    )
    func whole() throws {
        let data = Fixture.mintedFLAC(["TITLE=A"], padding: 16)
        var edited = try Fixture.metadata(data)
        edited.title = String(repeating: "t", count: 100)
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(!plan.edit.keepsLength)
        let (blocks, audio) = Fixture.flacBlocks(saved)
        #expect(blocks.map(\.type) == [0, 4, 1])
        #expect(blocks[2].body.count == 8192)
        #expect(saved[audio...] == data[Fixture.flacBlocks(data).audio...])
    }

    @Test(
        "The comments fill the blocks exactly: the padding goes; two bytes short of that, the file is written whole"
    )
    func exactFill() throws {
        // Padding of 10 bytes is 14 with its header; an entry 14 bytes longer leaves none.
        let data = Fixture.mintedFLAC(["TITLE=A"], padding: 10)
        var edited = try Fixture.metadata(data)
        edited.title = "A" + String(repeating: "b", count: 14)
        let exact = try Fixture.saved(edited, data)
        #expect(exact.plan.edit.keepsLength)
        #expect(Fixture.flacBlocks(exact.data).blocks.map(\.type) == [0, 4])

        edited.title = "A" + String(repeating: "b", count: 12)
        let short = try Fixture.saved(edited, data)
        #expect(!short.plan.edit.keepsLength, "two bytes cannot be a padding block")
        #expect(Fixture.flacBlocks(short.data).blocks.last?.body.count == 8192)
    }

    @Test(
        "A file with no comments gets a block before its padding, and one with no padding is written whole"
    )
    func noBlock() throws {
        let data = Fixture.mintedFLAC(nil, padding: 512)
        let edited = SoundMetadata(title: "T")
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(plan.edit.keepsLength)
        #expect(Fixture.flacBlocks(saved).blocks.map(\.type) == [0, 4, 1])
        #expect(try Fixture.comments(saved) == ["TITLE=T"])

        let bare = Fixture.mintedFLAC(["TITLE=A"], padding: nil)
        let written = try Fixture.saved(SoundMetadata(title: "Bb"), bare)
        #expect(!written.plan.edit.keepsLength)
        #expect(Fixture.flacBlocks(written.data).blocks.map(\.type) == [0, 4, 1])
    }

    @Test("A FLAC file behind an ID3v2 tag: the edit lands after the tag, which stays as it was")
    func behindID3() throws {
        let tag = SoundTestWriter.tag(
            version: 3,
            SoundTestWriter.frame("TIT2", SoundTestWriter.latin1("ignored")) + [UInt8](
                repeating: 0,
                count: 64
            )
        )
        let data = try Data(tag) + Fixture.bytes("lavf-tagged.flac")
        var edited = try Fixture.metadata(data)
        edited.album = "Another Album"
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(plan.edit.tailStart == UInt64(tag.count + 4))
        #expect(saved.prefix(tag.count) == Data(tag))
        #expect(try Fixture.tags(saved).album == "Another Album")
        #expect(try Fixture.comments(saved, from: tag.count).contains("album=Another Album"))
    }

    @Test("An edit that changes nothing plans nothing, and a text past 64 KiB is refused")
    func refusals() throws {
        let data = try Fixture.bytes("lavf-tagged.flac")
        var edited = try Fixture.metadata(data)
        edited.title = (edited.title ?? "") + "  "
        #expect(try Fixture.plan(edited, data) == nil, "trimmed, it is the same title")
        edited.comment = String(repeating: "c", count: 64 * 1024 + 1)
        #expect(throws: SoundEditRefusal.textTooLong) { try Fixture.plan(edited, data) }
    }
}
