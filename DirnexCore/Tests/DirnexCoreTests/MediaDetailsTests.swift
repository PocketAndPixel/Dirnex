import Foundation
import Testing

@testable import DirnexCore

/// Get Info's film details as the core reads them (PLAN.md §M46 ▸ Slice 1), against FFmpeg's fixtures,
/// whose numbers are `ffprobe`'s, and Matroska files minted here for what FFmpeg never writes.
///
/// The reader was also run over the 546 films on the development Mac's share and in its home folder on
/// 2026-12-15 and compared with `ffprobe` track by track; the differences left are PLAN.md's.
@Suite("Media details")
struct MediaDetailsTests {
    static func fixture(_ name: String, folder: String) throws -> MediaDetails {
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: nil,
                subdirectory: "Fixtures/\(folder)"
            )
        )
        return try MediaDetails(source: FileByteSource(url: url))
    }

    static func frameRate(_ track: MediaTrackDetails) -> Double {
        track.video?.frameRate ?? 0
    }

    // MARK: - MP4 and MOV

    @Test(
        "an HDR10 HEVC MP4: Main 10 at level 1, PQ, 10 bits, E-AC-3 5.1 and AC-3 stereo with their rates"
    )
    func hevcMP4() throws {
        let details = try Self.fixture("lavf-hevc-hdr.mp4", folder: "MP4")
        #expect(details.container == .mpeg4)
        #expect(details.duration == 0.25025)
        #expect(details.encodedDate == nil, "FFmpeg's bit-exact header has no creation time")
        #expect(details.tracks.map(\.kind) == [.video, .audio, .audio])
        #expect(details.tracks.map(\.position) == [1, 2, 3])
        let video = details.tracks[0]
        #expect([video.codec, video.profile, video.level] == ["HEVC", "Main 10", "1"])
        #expect(video.language == nil, "und")
        #expect(video.bitRate == 24263, "ffprobe's, from the samples' sizes: btrt has no average")
        let picture = try #require(video.video)
        #expect(picture.width == 64 && picture.height == 36)
        #expect(abs(Self.frameRate(video) - 24000 / 1001) < 0.0001)
        #expect(picture.bitDepth == 10)
        #expect(picture.dynamicRange == .perceptualQuantizer)
        #expect(picture.scan == nil, "an MP4 does not say")
        let surround = details.tracks[1]
        #expect([surround.codec, surround.language] == ["E-AC-3", "rus"])
        #expect(surround.bitRate == 384_000)
        #expect(surround.audio == AudioDetails(channels: 6, sampleRate: 48000))
        let stereo = details.tracks[2]
        #expect([stereo.codec, stereo.language] == ["AC-3", "eng"])
        #expect(stereo.bitRate == 192_000)
        #expect(stereo.audio == AudioDetails(channels: 2, sampleRate: 48000))
    }

    @Test("the movie header's creation time, counted from 1904")
    func creationDate() throws {
        let url = try MP4FileTests.url("lavf-hevc-hdr.mp4")
        var bytes = try [UInt8](Data(contentsOf: url))
        let header = try #require(
            bytes.indices.first { Array(bytes[$0..<$0 + 4]) == Array("mvhd".utf8) }
        )
        // 2026-12-15 12:00 UTC, after the version and flags.
        bytes.replaceSubrange(header + 8..<header + 12, with: MP4TestWriter.be32(3_880_180_800))
        let details = try MediaDetails(source: DataByteSource(Data(bytes)))
        #expect(details.encodedDate == Date(timeIntervalSince1970: 1_797_336_000))
    }

    @Test("H.264 and AAC in MP4: High at level 1, LC at 16 kHz, the rates ffprobe gives, Timed Text")
    func grouped() throws {
        let details = try Self.fixture("lavf-grouped.mp4", folder: "MP4")
        #expect(details.duration == 20)
        let video = details.tracks[0]
        #expect([video.codec, video.profile, video.level] == ["H.264", "High", "1"])
        #expect(video.video?.bitDepth == 8)
        #expect(Self.frameRate(video) == 10)
        #expect(video.bitRate == 1687)
        let sounds = details.tracks.filter { $0.kind == .audio }
        #expect(sounds.map(\.codec) == ["AAC", "AAC"])
        #expect(sounds.map(\.profile) == ["LC", "LC"])
        #expect(sounds.map(\.language) == ["eng", "rus"])
        #expect(sounds.map(\.bitRate) == [16046, 16053])
        #expect(sounds.map(\.isEnabled) == [true, false], "the first of a group is the one enabled")
        #expect(
            sounds.compactMap(\.audio) == Array(
                repeating: AudioDetails(channels: 1, sampleRate: 16000),
                count: 2
            )
        )
        let texts = details.tracks.filter { $0.kind == .subtitle }
        #expect(texts.map(\.codec).allSatisfy { $0 == "Timed Text" })
        #expect(texts.map(\.language).prefix(3) == ["eng", "rus", "rus"])
        #expect(texts.allSatisfy { $0.bitRate == nil }, "a subtitle's rate means nothing")
    }

    @Test("a MOV is QuickTime, its Macintosh language numbers named")
    func quickTime() throws {
        let details = try Self.fixture("lavf-text.mov", folder: "MP4")
        #expect(details.container == .quickTime)
        #expect(details.tracks.map(\.language) == [nil, "en", "ru", "en", "ru", "ru"])
        #expect(details.tracks.first?.codec == "H.264")
        #expect(
            details.tracks.filter { $0.kind == .subtitle }.map(\.codec).allSatisfy { $0 == "QuickTime Text" }
        )
    }

    // MARK: - Matroska

    @Test(
        "the same streams in Matroska: the title, Lavf, default flags, and no depth for a lossy sound"
    )
    func hevcMatroska() throws {
        let details = try Self.fixture("lavf-hevc-hdr.mkv", folder: "Matroska")
        #expect(details.container == .matroska)
        #expect(details.title == "Test Pattern")
        #expect(details.muxingApp == "Lavf" && details.writingApp == "Lavf")
        #expect(details.duration == 0.256)
        #expect(details.tracks.map(\.isDefault) == [true, true, false])
        let video = details.tracks[0]
        #expect([video.codec, video.profile, video.level] == ["HEVC", "Main 10", "1"])
        #expect(video.video?.scan == .progressive)
        #expect(video.video?.bitDepth == 10)
        #expect(video.video?.dynamicRange == .perceptualQuantizer)
        #expect(abs(Self.frameRate(video) - 24000 / 1001) < 0.0001)
        #expect(details.tracks.map(\.bitRate) == [nil, nil, nil], "FFmpeg writes no statistics")
        #expect(
            details.tracks[1].audio == AudioDetails(channels: 6, sampleRate: 48000),
            "not 32 bits"
        )
        #expect(details.tracks[2].language == "eng")
    }

    @Test(
        "mkvmerge's statistics behind the SeekHead, a wrong record head, Dolby Vision, and the flags"
    )
    func mintedMatroska() throws {
        let details = try MediaDetails(source: MintedMatroska.file())
        #expect(details.title == "Minted")
        #expect(
            details.writingApp == "mkvmerge v88.0" && details.muxingApp == "libebml v1.4.5 + libmatroska v1.7.1"
        )
        #expect(details.encodedDate == Date(timeIntervalSince1970: 1_797_336_000))
        #expect(details.duration == 60)
        let video = details.tracks[0]
        #expect(
            [video.profile, video.level] == ["Main 10", "1"],
            "the parameter set's, not the head's"
        )
        #expect(video.bitRate == 15_618_202)
        #expect(video.language == nil)
        let picture = try #require(video.video)
        #expect(picture.frameRate == 24, "1440 frames over 60 s, with no DefaultDuration")
        #expect(picture.bitDepth == 10)
        #expect(picture.dynamicRange == .dolbyVision(profile: 8))
        #expect(picture.scan == nil)
        let commentary = details.tracks[1]
        #expect(
            [commentary.codec, commentary.profile, commentary.name] == [
                "AAC",
                "HE-AAC v2",
                "Director"
            ]
        )
        #expect(commentary.isCommentary && commentary.isDefault)
        #expect(commentary.bitRate == 96000, "its own tag, and not the one naming two tracks")
        #expect(commentary.audio == AudioDetails(channels: 2, sampleRate: 48000))
        let subtitle = details.tracks[2]
        #expect([subtitle.codec, subtitle.language] == ["SubRip", "en-US"])
        #expect(subtitle.isForced && !subtitle.isDefault && subtitle.isHearingImpaired)
        #expect(subtitle.bitRate == nil)
    }

    @Test("a statistics block that cannot be read costs the rates, not the details")
    func unreadableStatistics() throws {
        let details = try MediaDetails(source: MintedMatroska.file(tagsPosition: 1 << 40))
        #expect(details.tracks.count == 3)
        #expect(details.tracks.map(\.bitRate) == [nil, nil, nil])
        #expect(details.tracks[0].video?.frameRate == nil)
    }

    @Test("an interlaced picture says so, and PQ comes from Colour where the stream says nothing")
    func interlaced() throws {
        let colour = EBMLWriter.parent(
            0x55B0,
            [EBMLWriter.uint(0x55BA, 16), EBMLWriter.uint(0x55B2, 10)]
        )
        let track = MKV.track(1, type: 1, codec: "V_MPEG4/ISO/AVC", [
            EBMLWriter.uint(0x23E383, 40_000_000),
            MKV.video(width: 1920, height: 1080, [EBMLWriter.uint(0x9A, 1), colour])
        ])
        let details = try MediaDetails(
            source: MKV.file([MKV.info(duration: 1000), MKV.tracks([track])])
        )
        let picture = try #require(details.tracks.first?.video)
        #expect(picture.scan == .interlaced)
        #expect(picture.frameRate == 25)
        #expect(picture.bitDepth == 10)
        #expect(picture.dynamicRange == .perceptualQuantizer)
    }

    // MARK: - AVI and ASF

    @Test("an AVI: H.264 at 25 frames a second and AAC, with the rate its header declares")
    func avi() throws {
        let details = try MediaDetails(avi: AVICapturedTests.open())
        #expect(details.container == .avi)
        #expect(details.duration == 53.76)
        #expect(details.tracks.map(\.codec) == ["H.264", "AAC"])
        #expect(details.tracks[0].video.map { "\($0.width)×\($0.height)" } == "1920×1080")
        #expect(abs((details.tracks[0].video?.frameRate ?? 0) - 25) < 0.000_001)
        #expect(details.tracks[1].audio?.sampleRate == 48000)
    }

    @Test("an ASF: Windows Media Video 8 and Audio 2, at ffprobe's rates")
    func asf() throws {
        let details = try MediaDetails(
            source: DataByteSource(ASFFixtures.data("lavf-wmv2-wmav2.asf"))
        )
        #expect(details.container == .asf)
        #expect(details.tracks.map(\.kind) == [.video, .audio])
        #expect(details.tracks[0].video.map { "\($0.width)×\($0.height)" } == "64×48")
        let sound = details.tracks[1]
        #expect(sound.audio == AudioDetails(channels: 1, sampleRate: 22050))
        #expect(sound.bitRate == 32000)
    }

    // MARK: - Reading

    @Test(
        "a container no reader here describes is refused by name, and bytes that are no film at all"
    )
    func unreadable() {
        let ogg = DataByteSource(Data("OggS".utf8) + Data(repeating: 0, count: 60))
        #expect(throws: MediaDetailsError.unreadable(.ogg)) { try MediaDetails(source: ogg) }
        let text = DataByteSource(Data("just some text, not a film".utf8))
        #expect(throws: MediaDetailsError.unreadable(nil)) { try MediaDetails(source: text) }
        #expect(MediaDetails.readableContainers.contains(.webM))
    }

    @Test("WebM by its doc type")
    func webM() throws {
        let source = MKV.file(docType: "webm", [MKV.info(duration: 1000), MKV.plainTracks])
        #expect(try MediaDetails(source: source).container == .webM)
    }
}

/// A Matroska file as mkvmerge lays one out, with what FFmpeg never writes: a `SeekHead` naming `Tags`
/// past the first cluster, mkvmerge's statistics in them (with FFmpeg's language suffix on the names),
/// `DateUTC`, a Dolby Vision mapping, an `hvcC` whose head is wrong, and the accessibility flags.
enum MintedMatroska {
    static let tagsID: UInt32 = 0x1254C367

    static func file(tagsPosition: UInt64? = nil) -> DataByteSource {
        func layout(_ position: UInt64) -> [[UInt8]] {
            [
                MKV.seekHead([(tagsID, position)]),
                MKV.void(32),
                info,
                tracks,
                MKV.cluster(time: 0, []),
                tags
            ]
        }
        let position = tagsPosition ?? MKV.positions(layout(0))[5]
        return MKV.file(layout(position))
    }

    static let info = EBMLWriter.parent(0x1549A966, [
        EBMLWriter.uint(0x2AD7B1, 1_000_000), EBMLWriter.float(0x4489, 60000),
        EBMLWriter.string(0x7BA9, "Minted"),
        EBMLWriter.string(0x4D80, "libebml v1.4.5 + libmatroska v1.7.1"),
        EBMLWriter.string(0x5741, "mkvmerge v88.0"),
        // 2026-12-15 12:00 UTC, in nanoseconds from 2001.
        EBMLWriter.sint(0x4461, 819_028_800 * 1_000_000_000)
    ])

    /// Profile 8, level 6, with an RPU and a base layer (Dolby's ISO-BMFF spec, §3.2).
    static let dolbyVision: [UInt8] = [1, 0, 0x10, 0x35, 0x10] + Array(repeating: 0, count: 19)

    static let tracks = MKV.tracks([
        MKV.track(1, type: 1, codec: "V_MPEGH/ISO/HEVC", [
            EBMLWriter.element(0x63A2, HEVCRecordFixture.record(level: 0x5A, depth: 0xF8)),
            EBMLWriter.string(0x22B59C, "und"),
            MKV.video(width: 3840, height: 2160),
            EBMLWriter.parent(0x41E4, [
                EBMLWriter.uint(0x41E7, 0x6476_7643),
                EBMLWriter.element(0x41ED, dolbyVision)
            ])
        ]),
        MKV.track(2, type: 2, codec: "A_AAC", [
            EBMLWriter.element(0x63A2, [0xEB, 0x09, 0x88, 0x00]),
            EBMLWriter.string(0x22B59C, "rus"),
            EBMLWriter.string(0x536E, "Director"),
            EBMLWriter.uint(0x55AF, 1),
            EBMLWriter.parent(0xE1, [
                EBMLWriter.float(0xB5, 24000), EBMLWriter.float(0x78B5, 48000),
                EBMLWriter.uint(0x9F, 2)
            ])
        ]),
        MKV.track(3, type: 17, codec: "S_TEXT/UTF8", [
            EBMLWriter.string(0x22B59C, "eng"),
            EBMLWriter.string(0x22B59D, "en-US"),
            EBMLWriter.uint(0x88, 0),
            EBMLWriter.uint(0x55AA, 1),
            EBMLWriter.uint(0x55AB, 1)
        ])
    ])

    static let tags = EBMLWriter.parent(tagsID, [
        tag(tracks: [1000], [
            ("BPS-eng", "15618202"), ("DURATION-eng", "00:01:00.000000000"),
            ("NUMBER_OF_FRAMES-eng", "1440"), ("NUMBER_OF_BYTES-eng", "117136515")
        ]),
        tag(tracks: [2000, 3000], [("BPS", "1")]),
        tag(tracks: [2000], [("bps", "96000")])
    ])

    static func tag(tracks: [UInt64], _ pairs: [(String, String)]) -> [UInt8] {
        EBMLWriter.parent(
            0x7373,
            [EBMLWriter.parent(0x63C0, tracks.map { EBMLWriter.uint(0x63C5, $0) })]
                + pairs.map { name, value in
                    EBMLWriter.parent(
                        0x67C8,
                        [EBMLWriter.string(0x45A3, name), EBMLWriter.string(0x4487, value)]
                    )
                }
        )
    }
}
