import Foundation
import Testing

@testable import DirnexCore

/// A picture taken as a song's cover (PLAN.md §M46 ▸ Slice 10): its size read from its own header, as a
/// FLAC block states it, and which of a song's pictures an edit of the cover acts on.
@Suite("Sound cover")
struct SoundCoverTests {
    private typealias Fixture = SoundEditFixture

    @Test(
        "The fixtures' pictures: FFmpeg's PNG reads as its FLAC block states it, LAME's JPEG past its tables"
    )
    func fixtures() throws {
        let png = try Fixture.png()
        #expect(png.format == .png && png.mimeType == "image/png")
        // What FFmpeg stated for the same picture in `lavf-tagged.flac`: 16×16, 24 bits, no palette.
        let stated = try #require(try Fixture.tags(Fixture.bytes("lavf-tagged.flac")).pictures.first)
        #expect([png.width, png.height] == [stated.width, stated.height])
        #expect(png.width == 16 && png.height == 16 && png.depth == 24 && png.colors == 0)

        let jpeg = try Fixture.jpeg()
        #expect(jpeg.format == .jpeg && jpeg.mimeType == "image/jpeg")
        #expect(jpeg.width == 16 && jpeg.height == 16 && jpeg.depth == 24 && jpeg.colors == 0)
        #expect(jpeg.mp4DataType == 13 && png.mp4DataType == 14)
    }

    @Test(
        "Minted headers: progressive, grey, CMYK, 12-bit, fill bytes, a palette's colours, grey with alpha, RGBA"
    )
    func minted() throws {
        let app0: [UInt8] = [0xFF, 0xE0, 0, 6, 0x4A, 0x46, 0x49, 0x46]
        let jpegs: [(Data, [Int])] = [
            (
                Fixture.mintedJPEG(width: 3000, height: 2000, frame: 0xC2, before: app0),
                [3000, 2000, 24, 0]
            ),
            (Fixture.mintedJPEG(width: 640, height: 480, components: 1), [640, 480, 8, 0]),
            (Fixture.mintedJPEG(width: 500, height: 500, components: 4), [500, 500, 32, 0]),
            (Fixture.mintedJPEG(width: 7, height: 9, precision: 12, frame: 0xC1), [7, 9, 36, 0]),
            (Fixture.mintedJPEG(width: 10, height: 20, before: [0xFF, 0xFF, 0xFF]), [10, 20, 24, 0])
        ]
        let pngs: [(Data, [Int])] = [
            (
                Fixture.mintedPNG(width: 300, height: 200, bitDepth: 4, colorType: 3, palette: 5),
                [300, 200, 24, 5]
            ),
            (Fixture.mintedPNG(width: 2, height: 2, bitDepth: 16, colorType: 4), [2, 2, 32, 0]),
            (Fixture.mintedPNG(width: 1200, height: 1200, colorType: 6), [1200, 1200, 32, 0]),
            (Fixture.mintedPNG(width: 1, height: 1, bitDepth: 1, colorType: 0), [1, 1, 1, 0])
        ]
        for (format, cases) in [(SoundCover.Format.jpeg, jpegs), (.png, pngs)] {
            for (data, expected) in cases {
                let cover = try #require(SoundCover(data: data))
                #expect(cover.format == format)
                #expect([cover.width, cover.height, cover.depth, cover.colors] == expected)
                #expect(cover.data == data)
            }
        }
    }

    @Test(
        "Not a cover: a GIF, a JPEG with no frame header, a PNG without IHDR first, no size, nothing, too much"
    )
    func refused() {
        let gif = Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0, 0, 0, 0x3B])
        var noFrame = [UInt8](Fixture.mintedJPEG(width: 10, height: 10))
        noFrame.removeSubrange(2..<2 + 2 + 8 + 9)
        let tablesOnly = Data([0xFF, 0xD8, 0xFF, 0xC4, 0, 2, 0xFF, 0xD9])
        var otherFirst = [UInt8](Fixture.mintedPNG(width: 10, height: 10, colorType: 2))
        otherFirst.replaceSubrange(12..<16, with: Array("gAMA".utf8))
        var huge = Fixture.mintedPNG(width: 10, height: 10, colorType: 2)
        huge += Data(count: SoundCover.limit + 1 - huge.count)
        let atLimit = huge.prefix(SoundCover.limit)
        #expect(SoundCover(data: gif) == nil)
        #expect(SoundCover(data: Data(noFrame)) == nil)
        #expect(SoundCover(data: tablesOnly) == nil)
        #expect(SoundCover(data: Data(otherFirst)) == nil)
        #expect(SoundCover(data: Fixture.mintedJPEG(width: 0, height: 10)) == nil)
        #expect(SoundCover(data: Fixture.mintedPNG(width: 10, height: 10, colorType: 5)) == nil)
        #expect(SoundCover(data: Data()) == nil)
        #expect(SoundCover(data: huge) == nil)
        #expect(SoundCover(data: atLimit) != nil, "the limit itself is taken")
    }

    @Test("The cover is the first front cover, else the first picture, which an MP4's always is")
    func coverIndex() {
        func tags(_ types: [Int?]) -> MediaTags {
            var tags = MediaTags()
            tags.pictures = types.enumerated().map { index, type in
                MediaPicture(
                    type: type,
                    mimeType: "image/jpeg",
                    location: UInt64(index)..<UInt64(index + 1)
                )
            }
            return tags
        }
        #expect(tags([]).coverIndex == nil)
        #expect(tags([4, 0, 3, 3]).coverIndex == 2)
        #expect(tags([4, 0]).coverIndex == 0)
        #expect(tags([nil, nil]).coverIndex == 0)
    }

    @Test(
        "A change of the cover: the new one first, the one shown taken out, nothing where nothing changes"
    )
    func change() throws {
        let png = try Fixture.png()
        let jpeg = try Fixture.jpeg()
        let flac = try Fixture.bytes("lavf-tagged.flac")
        let pictures = try Fixture.tags(flac).pictures
        let source = DataByteSource(flac)

        let set = try #require(
            try SoundPictureChange(.set(jpeg), pictures: pictures, source: source)
        )
        #expect(set.removed == 0 && set.added == jpeg)
        #expect(set.slots(count: 1) == [.cover(jpeg)])
        let gone = try #require(try SoundPictureChange(.remove, pictures: pictures, source: source))
        #expect(gone.slots(count: 1).isEmpty)
        #expect(try SoundPictureChange(nil, pictures: pictures, source: source) == nil)
        #expect(
            try SoundPictureChange(.set(png), pictures: pictures, source: source) == nil,
            "the cover it already has"
        )
        #expect(try SoundPictureChange(.remove, pictures: [], source: source) == nil)
        var flipped = png.data
        flipped[flipped.count - 20] ^= 0xFF
        let lookalike = try #require(SoundCover(data: flipped))
        #expect(lookalike.isWritten(as: pictures[0]), "the same size, type and name")
        #expect(
            try SoundPictureChange(.set(lookalike), pictures: pictures, source: source) != nil,
            "other bytes are another cover"
        )

        var back = pictures[0]
        back.type = 4
        let behind = try #require(
            try SoundPictureChange(.set(png), pictures: [back], source: source)
        )
        #expect(behind.removed == 0, "the same bytes as a back cover are still the cover to replace")
        let three = try #require(
            try SoundPictureChange(.set(jpeg), pictures: [back, pictures[0], back], source: source)
        )
        #expect(three.slots(count: 3) == [.cover(jpeg), .kept(0), .kept(2)])
    }
}
