import Foundation
import Testing

@testable import DirnexCore

/// What an MP4 track's sample description says, for what FFmpeg's fixtures never write (PLAN.md §M46 ▸
/// Slice 1): E-AC-3 7.1, the all-zero `dac3` a series of UHD films carries, an `esds` declaring a rate
/// its samples do not hold, MP3 inside `mp4a`, QuickTime's version 2 sound entry, Dolby Vision, HLG and a
/// phone's portrait matrix.
@Suite("MP4 track shapes")
struct MP4TrackShapeTests {
    typealias Writer = MP4TestWriter

    /// A one-track movie: `handler` names the kind, `entry` is the whole sample entry, and `sizes` the
    /// samples' sizes over `duration` ticks of 1000 a second.
    static func movie(
        handler: String,
        entry: [UInt8],
        sizes: [Int] = [],
        duration: Int = 1000,
        turned: Bool = false
    ) throws -> MP4File {
        let matrix = turned
            ? Writer.be32(0) + Writer.be32(0x10000) + Writer.be32(0) + Writer.be32(
                -0x10000 & 0xFFFF_FFFF
            )
            + Writer.be32(0) + Writer.be32(0) + Writer.be32(0) + Writer.be32(0) + Writer.be32(
                0x4000_0000
            )
            : Writer.be32(0x10000) + Writer.be32(0) + Writer.be32(0) + Writer.be32(0) + Writer.be32(
                0x10000
            )
            + Writer.be32(0) + Writer.be32(0) + Writer.be32(0) + Writer.be32(0x4000_0000)
        let trackHeader = Writer.box(
            "tkhd",
            [0, 0, 0, 3], Writer.be32(0), Writer.be32(0), Writer.be32(1), Writer.be32(0),
            Writer.be32(duration),
            Writer.be64(0), Writer.be16(0), Writer.be16(0), Writer.be16(0), Writer.be16(0), matrix,
            Writer.be32(0), Writer.be32(0)
        )
        let mediaHeader = Writer.box(
            "mdhd",
            Writer.be32(0), Writer.be32(0), Writer.be32(0), Writer.be32(1000),
            Writer.be32(duration),
            Writer.be16(0x55C4), Writer.be16(0)
        )
        let handlerBox = Writer.box(
            "hdlr",
            Writer.be32(0),
            Writer.be32(0),
            Array(handler.utf8),
            Array(repeating: 0, count: 13)
        )
        let table = Writer.box(
            "stbl",
            Writer.box("stsd", Writer.be32(0), Writer.be32(1), entry),
            Writer.box(
                "stsz",
                Writer.be32(0),
                Writer.be32(0),
                Writer.be32(sizes.count),
                sizes.flatMap(Writer.be32)
            )
        )
        let media = Writer.box("mdia", mediaHeader, handlerBox, Writer.box("minf", table))
        let header = Writer.box(
            "mvhd",
            Writer.be32(0), Writer.be32(0), Writer.be32(0), Writer.be32(1000), Writer.be32(duration)
        )
        let file = Writer.box("ftyp", Array("isom".utf8), Writer.be32(0))
            + Writer.box("moov", header, Writer.box("trak", trackHeader, media))
        return try MP4File(source: DataByteSource(Data(file)))
    }

    /// The details of `file`'s one track.
    static func details(_ file: MP4File, container: MediaContainer = .mpeg4) throws -> MediaTrackDetails {
        try #require(MediaDetails(mp4: file, container: container).tracks.first)
    }

    /// A version 0 sound entry of `format` claiming `channels` at `rate`, with `boxes` after it.
    static func sound(
        _ format: String,
        channels: Int = 2,
        bits: Int = 16,
        rate: Int = 48000,
        _ boxes: [UInt8]...
    ) -> [UInt8] {
        let body = Array(repeating: 0, count: 6) + Writer.be16(1) + Writer.be16(0) + Writer.be16(0) + Writer.be32(
            0
        )
            + Writer.be16(channels) + Writer.be16(bits) + Writer.be16(0) + Writer.be16(0) + Writer.be32(
                rate << 16
            )
        return Writer.box(format, body, boxes.flatMap(\.self))
    }

    /// A visual entry of `format`, `width` by `height`, with `boxes` after it.
    static func picture(_ format: String, width: Int, height: Int, _ boxes: [UInt8]...) -> [UInt8] {
        let body = Array(repeating: 0, count: 6) + Writer.be16(1) + Array(repeating: 0, count: 16)
            + Writer.be16(width) + Writer.be16(height) + Writer.be32(0x48_0000) + Writer.be32(
                0x48_0000
            )
            + Writer.be32(0) + Writer.be16(1) + Array(repeating: 0, count: 32) + Writer.be16(24) + Writer.be16(
                0xFFFF
            )
        return Writer.box(format, body, boxes.flatMap(\.self))
    }

    @Test("E-AC-3 7.1: 5.1 in the independent substream, two more behind the dependent one")
    func enhancedSevenOne() throws {
        let dec3 = AACAudioConfigurationTests.pack([
            (1024, 13), (0, 3), (0, 2), (16, 5), (0, 1), (0, 1), (0, 3), (7, 3), (1, 1), (0, 3),
            (1, 4),
            (0b0_1000_0000, 9)
        ])
        let file = try Self.movie(
            handler: "soun",
            entry: Self.sound("ec-3", Writer.box("dec3", [UInt8](dec3)))
        )
        #expect(file.tracks[0].shape.channels == 8, "the entry's own 2 means nothing")
        #expect(file.tracks[0].shape.bitRate == 1_024_000)
    }

    @Test("an all-zero dac3 says nothing: no channels, and the rate from the samples")
    func emptyAC3() throws {
        let entry = Self.sound("ac-3", Writer.box("dac3", [0, 0, 0]))
        let file = try Self.movie(
            handler: "soun",
            entry: entry,
            sizes: Array(repeating: 1000, count: 10)
        )
        #expect(file.tracks[0].shape.channels == nil)
        #expect(file.tracks[0].shape.bitRate == 80000, "10 000 bytes over a second")
        #expect(try Self.details(file).codec == "AC-3")
        #expect(try Self.details(file).audio?.channels == nil, "the entry's own 2 means nothing")
    }

    @Test("an all-zero dac3 before an entry counting eight: the count, as the films' muxer set it")
    func emptyAC3CountedEntry() throws {
        let entry = Self.sound("ac-3", channels: 8, Writer.box("dac3", [0, 0, 0]))
        let file = try Self.movie(handler: "soun", entry: entry)
        #expect(file.tracks[0].shape.channels == nil)
        #expect(try Self.details(file).audio?.channels == 8)
    }

    @Test("the samples' rate before the rate esds declares, as an action camera's AAC needs")
    func measuredBeforeDeclared() throws {
        let entry = Self.sound(
            "mp4a",
            Writer.box("esds", [0, 0, 0, 0], Self.elementaryStream(object: 0x40, average: 48000))
        )
        let measured = try Self.movie(
            handler: "soun",
            entry: entry,
            sizes: Array(repeating: 2350, count: 10)
        )
        #expect(measured.tracks[0].shape.bitRate == 188_000)
        #expect(
            try Self.details(measured).audio == AudioDetails(channels: 2, sampleRate: 48000)
        )
        #expect(try Self.details(measured).profile == "LC")
        let declared = try Self.movie(handler: "soun", entry: entry)
        #expect(declared.tracks[0].shape.bitRate == 48000, "with no sizes, what it declares")
    }

    @Test("MP3 inside mp4a, by its object type")
    func mp3() throws {
        let entry = Self.sound(
            "mp4a",
            Writer.box("esds", [0, 0, 0, 0], Self.elementaryStream(object: 0x6B, average: 0))
        )
        let details = try Self.details(Self.movie(handler: "soun", entry: entry))
        #expect(details.codec == "MP3")
    }

    @Test(
        "QuickTime's version 2 entry: the rate as a double, the channels and the depth as 32-bit counts"
    )
    func versionTwo() throws {
        var body = Array(repeating: UInt8(0), count: 6) + Writer.be16(1) + Writer.be16(2) + Writer.be16(
            0
        )
        body += Writer.be32(0) + Writer.be16(3) + Writer.be16(16) + Writer.be16(0xFFFE) + Writer.be16(
            0
        )
        body += Writer.be32(0x10000) + Writer.be32(72)
        body += Writer.be64(Int(Double(96000).bitPattern)) + Writer.be32(6) + Writer.be32(
            0x7F00_0000
        )
        body += Writer.be32(24) + Writer.be32(0) + Writer.be32(18) + Writer.be32(1)
        let details = try Self.details(
            Self.movie(handler: "soun", entry: Writer.box("lpcm", body)),
            container: .quickTime
        )
        #expect(
            details.audio == AudioDetails(channels: 6, sampleRate: 96000, bitDepth: 24),
            "a depth for PCM"
        )
    }

    @Test(
        "Dolby Vision's record before the transfer; HLG by colr; a phone's portrait turned upright"
    )
    func pictures() throws {
        let colour = Writer.box(
            "colr",
            Array("nclx".utf8),
            Writer.be16(9),
            Writer.be16(18),
            Writer.be16(9),
            [0]
        )
        let dolby = try Self.movie(
            handler: "vide",
            entry: Self.picture(
                "dvh1",
                width: 3840,
                height: 2160,
                Writer.box("dvvC", MintedMatroska.dolbyVision),
                colour
            )
        )
        #expect(try Self.details(dolby).video?.dynamicRange == .dolbyVision(profile: 8))
        let portrait = try Self.movie(
            handler: "vide",
            entry: Self.picture(
                "hvc1",
                width: 1920,
                height: 1080,
                colour,
                Writer.box("pasp", Writer.be32(4), Writer.be32(3))
            ),
            sizes: Array(repeating: 100, count: 30),
            turned: true
        )
        let upright = try #require(try Self.details(portrait).video)
        #expect(upright.width == 1080 && upright.height == 1920)
        #expect(upright.pixelAspectRatio == .init(horizontal: 4, vertical: 3))
        #expect(upright.frameRate == 30)
        #expect(upright.dynamicRange == .hybridLogGamma)
    }

    /// An `ES_Descriptor` holding a `DecoderConfigDescriptor` of `object`, declaring `average` bits a
    /// second, and AAC LC's configuration at 48 kHz in stereo.
    static func elementaryStream(object: UInt8, average: Int) -> [UInt8] {
        let specific: [UInt8] = [5, 2, 0x11, 0x90]
        let config = [4, UInt8(13 + specific.count), object, 0x15, 0, 0, 0] + Writer.be32(average) + Writer.be32(
            average
        )
            + specific
        return [3, UInt8(3 + config.count), 0, 1, 0] + config
    }
}
