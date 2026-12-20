import Foundation
import Testing

@testable import DirnexCore

/// How a file's tags settle into `MediaTags` (PLAN.md §M46 ▸ Slice 2): which name wins a field, what is
/// listed besides, and a FLAC file's comments and blocks read around the cases its encoders never write.
@Suite("Media tags")
struct MediaTagsTests {
    typealias Writer = SoundTestWriter

    static func comments(_ pairs: [String]) throws -> MediaTags {
        var builder = MediaTagsBuilder()
        let block = try #require(VorbisComments(Data(Writer.vorbisComments(pairs))))
        block.add(to: &builder)
        return builder.build()
    }

    @Test(
        "DATE wins over YEAR whichever comes first; a YEAR that says more is listed, one that agrees is not"
    )
    func ranks() throws {
        let differing = try Self.comments(["YEAR=2014", "DATE=2015-02-01", "TITLE=x"])
        #expect(differing.date == "2015-02-01")
        #expect(differing.other == [MediaTagEntry(name: "YEAR", value: "2014")])
        let agreeing = try Self.comments(["ALBUMARTIST=Band", "ALBUM ARTIST=Band"])
        #expect(agreeing.albumArtist == "Band")
        #expect(agreeing.other.isEmpty)
        let yearAlone = try Self.comments(["YEAR=2018"])
        #expect(yearAlone.date == "2018", "97 FLAC files on the share have only YEAR")
    }

    @Test("names are case-blind, values are trimmed, and an empty one says nothing")
    func spelling() throws {
        let tags = try Self.comments(
            ["title=  Lower  ", "Album Artist=Mixed", "GENRE=", "COMPOSER= ", "lyrics=La"]
        )
        #expect(tags.title == "Lower")
        #expect(tags.albumArtist == "Mixed")
        #expect(tags.genre == nil && tags.composer == nil)
        #expect(
            tags.other == [MediaTagEntry(name: "lyrics", value: "La")],
            "listed as the file spells it"
        )
    }

    @Test("several values joined, a repeat once; positions with and without a count")
    func valuesAndPositions() throws {
        let tags = try Self.comments([
            "ARTIST=One", "ARTIST=Two", "ARTIST=One",
            "TRACKNUMBER=03/20", "TRACKTOTAL=20", "DISCNUMBER=1", "TOTALDISCS=2", "DISCTOTAL=3"
        ])
        #expect(tags.artist == "One; Two")
        #expect([tags.trackNumber, tags.trackCount] == [3, 20])
        #expect([tags.discNumber, tags.discCount] == [1, 3], "DISCTOTAL before TOTALDISCS")
        #expect(tags.other == [MediaTagEntry(name: "TOTALDISCS", value: "2")])
    }

    @Test("a track that is not a number keeps its text; a count that disagrees is listed")
    func oddPositions() throws {
        let vinyl = try Self.comments(["TRACKNUMBER=A1"])
        #expect(vinyl.trackNumber == nil)
        #expect(vinyl.other == [MediaTagEntry(name: "TRACKNUMBER", value: "A1")])
        let disagreeing = try Self.comments(["TRACKNUMBER=3/12", "TOTALTRACKS=13"])
        #expect(disagreeing.trackCount == 12)
        #expect(disagreeing.other == [MediaTagEntry(name: "TOTALTRACKS", value: "13")])
    }

    @Test("positions: a number, padded, with a count, spaced; anything else is none")
    func positions() {
        #expect(MediaTagsBuilder.position("7").map { [$0.number, $0.count ?? -1] } == [7, -1])
        #expect(MediaTagsBuilder.position("07/09").map { [$0.number, $0.count ?? -1] } == [7, 9])
        #expect(MediaTagsBuilder.position(" 3 / 20 ").map { [$0.number, $0.count ?? -1] } == [3, 20])
        #expect(MediaTagsBuilder.position("3/").map { [$0.number, $0.count ?? -1] } == [3, -1])
        #expect(MediaTagsBuilder.position("x") == nil)
        #expect(MediaTagsBuilder.position("٣") == nil, "digits outside ASCII")
        #expect(MediaTagsBuilder.position("") == nil)
    }

    @Test(
        "a comment that is not UTF-8 is read as Latin-1; a pair with no = is skipped; a cover in base64 is not listed"
    )
    func oddComments() throws {
        var bytes = Writer.le32(4) + Array("test".utf8) + Writer.le32(3)
        let latin: [UInt8] = Array("TITLE=Caf".utf8) + [0xE9]
        bytes += Writer.le32(latin.count) + latin
        bytes += Writer.le32(5) + Array("NOEQU".utf8)
        let cover = Array("METADATA_BLOCK_PICTURE=AAAA".utf8)
        bytes += Writer.le32(cover.count) + cover
        let block = try #require(VorbisComments(Data(bytes)))
        #expect(block.vendor == "test")
        var builder = MediaTagsBuilder()
        block.add(to: &builder)
        let tags = builder.build()
        #expect(tags.title == "Café")
        #expect(tags.other.isEmpty)
        #expect(VorbisComments(Data(Writer.le32(99) + Array("short".utf8))) == nil)
    }

    // MARK: - FLAC

    @Test(
        "FLAC: an unknown length leaves the duration and rate unknown; a blank checksum is reported"
    )
    func flacUnknownLength() throws {
        let bytes = Writer.flac(
            [(0, Writer.streamInfo(samples: 0)), (4, Writer.vorbisComments(["TITLE=t"]))]
        )
        let file = try FLACFile(source: DataByteSource(Data(bytes)))
        #expect(file.duration == nil && file.audioBitRate == nil)
        #expect(!file.hasChecksum)
        #expect(file.sampleRate == 44100 && file.channels == 2 && file.bitsPerSample == 16)
        #expect(file.tags.title == "t")
        #expect(file.audioStart == UInt64(bytes.count - 4))
    }

    @Test("FLAC: not one, a block past the end, and no STREAMINFO are refused")
    func flacRefusals() {
        #expect(throws: FLACError.notFLAC) { try FLACFile(source: DataByteSource(Data("OggS".utf8))) }
        var cut = Writer.flac([(0, Writer.streamInfo(samples: 10))], audio: [])
        cut.removeLast(5)
        #expect(throws: FLACError.damaged) { try FLACFile(source: DataByteSource(Data(cut))) }
        let noInfo = Writer.flac([(4, Writer.vorbisComments([]))])
        #expect(throws: FLACError.damaged) { try FLACFile(source: DataByteSource(Data(noInfo))) }
    }

    @Test("FLAC: two pictures in order, the second a back cover with no size given")
    func flacPictures() throws {
        func picture(type: Int, mime: String, width: Int, data: [UInt8]) -> [UInt8] {
            MP4TestWriter.be32(type) + MP4TestWriter.be32(mime.utf8.count) + Array(mime.utf8) + MP4TestWriter.be32(
                0
            )
                + MP4TestWriter.be32(width) + MP4TestWriter.be32(width) + MP4TestWriter.be32(24)
                + MP4TestWriter.be32(0) + MP4TestWriter.be32(data.count) + data
        }
        let bytes = Writer.flac([
            (0, Writer.streamInfo(samples: 44100)),
            (6, picture(type: 3, mime: "image/jpeg", width: 500, data: [1, 2, 3])),
            (6, picture(type: 4, mime: "image/png", width: 0, data: [4, 5]))
        ])
        let source = DataByteSource(Data(bytes))
        let pictures = try FLACFile(source: source).pictures
        #expect(pictures.map(\.type) == [3, 4])
        #expect(pictures.map(\.width) == [500, nil])
        #expect(try pictures.map { try $0.data(from: source) } == [Data([1, 2, 3]), Data([4, 5])])
    }
}
