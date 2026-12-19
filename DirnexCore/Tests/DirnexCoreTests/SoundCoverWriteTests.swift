import Foundation
import Testing

@testable import DirnexCore

/// A song's cover written into a FLAC `PICTURE` block (PLAN.md §M46 ▸ Slice 10), planned in memory and
/// read back by the core's reader: before every other picture and the comments, in the room the file keeps
/// or with the whole file, and the rest of the tags as they were.
@Suite("Sound cover write, FLAC")
struct SoundCoverWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = SoundTestWriter

    // MARK: - FLAC

    @Test("FLAC: a replaced cover goes into its block's place, the padding taking the difference")
    func flacReplaced() throws {
        let data = try Fixture.bytes("lavf-tagged.flac")
        let jpeg = try Fixture.jpeg()
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)

        #expect(plan.edit.keepsLength)
        #expect(saved.count == data.count)
        let (old, oldAudio) = Fixture.flacBlocks(data)
        let (blocks, audio) = Fixture.flacBlocks(saved)
        #expect(blocks.map(\.type) == [0, 6, 4, 1])
        let block = Fixture.flacPicture(
            type: 3,
            mime: "image/jpeg",
            width: 16,
            height: 16,
            jpeg.data
        )
        #expect([UInt8](blocks[1].body) == block)
        #expect(blocks[2].body == old[2].body, "the comments as they were")
        #expect(blocks[3].body.count == old[3].body.count - (block.count - old[1].body.count))
        #expect(saved[audio...] == data[oldAudio...])
        let tags = try Fixture.tags(saved)
        #expect(SoundMetadata(tags) == SoundMetadata(try Fixture.tags(data)))
        #expect(tags.pictures.map(\.type) == [3] && tags.pictures.map(\.width) == [16])
        #expect(try Fixture.pictures(saved) == [jpeg.data])
    }

    @Test("FLAC: a cover and a title in one plan, and the cover taken away with its block")
    func flacWithTextAndRemoved() throws {
        let data = try Fixture.bytes("lavf-tagged.flac")
        var edited = try Fixture.metadata(data)
        edited.title = "Четвёртый трек"
        let (both, _) = try Fixture.saved(edited, cover: .set(Fixture.jpeg()), data)
        #expect(try Fixture.tags(both).title == "Четвёртый трек")
        #expect(try Fixture.pictures(both) == [Fixture.jpeg().data])

        let (removed, plan) = try Fixture.saved(Fixture.metadata(data), cover: .remove, data)
        #expect(plan.edit.keepsLength)
        let (old, _) = Fixture.flacBlocks(data)
        let (blocks, _) = Fixture.flacBlocks(removed)
        #expect(blocks.map(\.type) == [0, 4, 1])
        #expect(blocks[2].body.count == old[3].body.count + 4 + old[1].body.count)
        #expect(try Fixture.tags(removed).pictures.isEmpty)
        #expect(try Fixture.comments(removed) == Fixture.comments(data))
    }

    @Test(
        "FLAC with no picture: the cover before the comments, or before the padding where there are none"
    )
    func flacAdded() throws {
        let jpeg = try Fixture.jpeg()
        let commented = Fixture.mintedFLAC(["TITLE=A"], padding: 1024)
        let (saved, plan) = try Fixture.saved(
            Fixture.metadata(commented),
            cover: .set(jpeg),
            commented
        )
        #expect(plan.edit.keepsLength)
        #expect(Fixture.flacBlocks(saved).blocks.map(\.type) == [0, 6, 4, 1])
        #expect(try Fixture.pictures(saved) == [jpeg.data])

        let bare = Fixture.mintedFLAC(nil, padding: 1024)
        let (alone, _) = try Fixture.saved(Fixture.metadata(bare), cover: .set(jpeg), bare)
        #expect(Fixture.flacBlocks(alone).blocks.map(\.type) == [0, 6, 1])
    }

    @Test(
        "FLAC with too little padding: the blocks written with 8 KiB of padding, the frames moved after them"
    )
    func flacNoRoom() throws {
        let jpeg = try Fixture.jpeg()
        let data = Fixture.mintedFLAC(["TITLE=A"], padding: 100)
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        #expect(!plan.edit.keepsLength)
        let (blocks, audio) = Fixture.flacBlocks(saved)
        #expect(blocks.map(\.type) == [0, 6, 4, 1])
        #expect(blocks[3].body.count == 8192)
        #expect(saved[audio...] == data[Fixture.flacBlocks(data).audio...])
    }

    @Test(
        "FLAC: the new cover goes before the comments and a back cover after them, the old front one taken out"
    )
    func flacOrder() throws {
        let png = try Fixture.png()
        let jpeg = try Fixture.jpeg()
        let backBytes = Fixture.mintedPNG(width: 10, height: 10, colorType: 2)
        let back = Fixture.flacPicture(type: 4, mime: "image/png", width: 10, height: 10, backBytes)
        let front = Fixture.flacPicture(type: 3, mime: "image/png", width: 16, height: 16, png.data)
        let data = Data(Writer.flac([
            (0, Writer.streamInfo(samples: 44100)),
            (4, Writer.vorbisComments(["TITLE=A"])),
            (6, back),
            (6, front),
            (1, [UInt8](repeating: 0, count: 2048))
        ]))
        #expect(try Fixture.tags(data).coverIndex == 1)

        let (saved, _) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        let blocks = Fixture.flacBlocks(saved).blocks
        #expect(blocks.map(\.type) == [0, 6, 4, 6, 1])
        #expect([UInt8](blocks[3].body) == back)
        #expect(try Fixture.tags(saved).pictures.map(\.type) == [3, 4])
        #expect(try Fixture.pictures(saved) == [jpeg.data, backBytes])

        let (removed, _) = try Fixture.saved(Fixture.metadata(data), cover: .remove, data)
        #expect(try Fixture.pictures(removed) == [backBytes], "the back cover stays")
    }

    @Test(
        "FLAC: a song whose only picture is not a front cover has that one replaced, as Get Info shows it"
    )
    func flacOnlyOther() throws {
        let png = try Fixture.png()
        let other = Fixture.flacPicture(type: 0, mime: "image/png", width: 16, height: 16, png.data)
        let data = Data(Writer.flac([
            (0, Writer.streamInfo(samples: 44100)),
            (6, other),
            (1, [UInt8](repeating: 0, count: 2048))
        ]))
        let jpeg = try Fixture.jpeg()
        let (saved, _) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        #expect(Fixture.flacBlocks(saved).blocks.map(\.type) == [0, 6, 1])
        #expect(try Fixture.pictures(saved) == [jpeg.data])
        #expect(try Fixture.tags(saved).pictures.map(\.type) == [3])
    }

    @Test(
        "FLAC: nothing to write for the cover a song has, stated 0×0 or not, or for taking one from none"
    )
    func flacUnchanged() throws {
        let png = try Fixture.png()
        let tagged = try Fixture.bytes("lavf-tagged.flac")
        #expect(try Fixture.plan(Fixture.metadata(tagged), cover: .set(png), tagged) == nil)

        let blank = Fixture.flacPicture(
            type: 3,
            mime: "image/png",
            width: 0,
            height: 0,
            depth: 0,
            png.data
        )
        let data = Data(
            Writer.flac([(0, Writer.streamInfo(samples: 44100)), (6, blank), (1, [0, 0, 0])])
        )
        #expect(try Fixture.tags(data).pictures.first?.width == nil)
        #expect(try Fixture.plan(Fixture.metadata(data), cover: .set(png), data) == nil)

        let bare = Fixture.mintedFLAC(["TITLE=A"], padding: 1024)
        #expect(try Fixture.plan(Fixture.metadata(bare), cover: .remove, bare) == nil)
    }

    @Test(
        "The read-back refuses a cover other than the one planned, and the old picture where it was replaced"
    )
    func readBackRefuses() throws {
        let data = try Fixture.bytes("lavf-tagged.flac")
        let jpeg = try Fixture.jpeg()
        let planned = try #require(try Fixture.plan(Fixture.metadata(data), cover: .set(jpeg), data)).plan
        let saved = Fixture.applied(planned.edit, to: data)
        let song = try Fixture.song(data)
        func reads(_ pictures: [SoundPictureSlot]) -> Bool {
            let plan = SoundTagPlan(
                edit: planned.edit,
                expected: planned.expected,
                vanishing: planned.vanishing,
                pictures: pictures
            )
            return song.readsAsPlanned(plan, chunkOffsets: nil, source: DataByteSource(saved))
        }
        #expect(reads([.cover(jpeg)]))
        #expect(!reads([.cover(try Fixture.png())]))
        #expect(!reads([.kept(0)]))
        #expect(!reads([.cover(jpeg), .kept(0)]))
        #expect(!reads([]))
    }
}
