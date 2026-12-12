import Foundation
import Testing

@testable import DirnexCore

/// The reader against the WMV sample on this Mac (PLAN.md §M44 ▸ Slice 1), captured sparsely by
/// `scripts/generate_asf_fixtures.py --capture`: 56 MB written by Microsoft's Windows Media Format SDK
/// 12, WMV3 at 2560×1440 and WMA v2, as 14 KB holding its 5 KiB header, the payload headers of its
/// first 120 packets and of 60 around its second key picture, and its simple index. No picture or sound
/// bytes are kept, so the gaps read as zeros, which parse as packets with nothing in them.
///
/// The expected numbers are FFmpeg's reading of the whole file, which a run of the demuxer over the
/// whole file matched object for object (1 489 objects, MD5s included) on 2026-12-09.
@Suite("WMV sample")
struct ASFCapturedTests {
    static func open() throws -> ASFFile {
        try ASFFile(source: SparseCaptureSource(fixture: "sample-1440p.wmv", folder: "ASF"))
    }

    @Test("the header: WMV3 and WMA v2, 53.777 seconds, 7 029 packets of 8000 bytes")
    func header() throws {
        let file = try Self.open()
        #expect(MediaSummary(asf: file).facts == "2560×1440 · Windows Media Video · WMA")
        #expect(file.durationSeconds == 53.777)
        #expect(file.properties.preroll == 1579)
        #expect(file.packetSize == 8000 && file.properties.packetCount == 7029)
        #expect(file.streams.map(\.number) == [1, 2])
        let picture = file.streams[0]
        #expect(picture.video?.compression == "WMV3")
        #expect(picture.extraData == Data([0x4D, 0xF9, 0x48, 0x01, 0x20]))
        #expect(picture.payloadExtensions == [.init(id: .sampleDuration, size: 2)])
        #expect(picture.averageFrameDuration == 40_000_000)
        let sound = file.streams[1]
        #expect(sound.audio?.formatTag == 0x0161 && sound.audio?.blockAlign == 5945)
        #expect(sound.audio?.sampleRate == 44100 && sound.audio?.channels == 2)
        #expect(sound.extraData.count == 10)
        #expect(sound.spread == nil, "a span of 1")
    }

    @Test("the first objects of each stream, as FFmpeg reads them")
    func firstObjects() throws {
        let file = try Self.open()
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let pictures = try (0..<8).compactMap { _ in try demuxer.next(track: 1) }
        #expect(pictures.map { $0.time / 1_000_000 } == [0, 40, 80, 120, 160, 200, 240, 280])
        #expect(
            pictures.map(\.data.count) == [104_242, 7817, 13295, 25559, 49695, 76650, 48090, 46664]
        )
        #expect(pictures.map(\.isKeyframe) == [true] + Array(repeating: false, count: 7))
        #expect(pictures.allSatisfy { $0.duration == 40_000_000 }, "each payload's sample duration")
        let sounds = try (0..<3).compactMap { _ in try demuxer.next(track: 2) }
        #expect(sounds.map { $0.time / 1_000_000 } == [0, 325, 696])
        #expect(sounds.allSatisfy { $0.data.count == 5945 && $0.isKeyframe })
    }

    @Test("the index: 57 seconds, and a seek to 5.5 s starts at the key picture at 5 s")
    func seek() throws {
        let file = try Self.open()
        let index = try #require(try file.simpleIndex())
        #expect(index.interval == 10_000_000 && index.entries.count == 57)
        #expect(index.packet(at: 5_500_000_000, prerollNanoseconds: file.prerollNanoseconds) == 659)
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        try demuxer.seek(to: 5_500_000_000, keyTrack: 1)
        let first = try #require(try demuxer.next(track: 1))
        #expect(first.time == 5_000_000_000 && first.data.count == 206_432)
        #expect(first.isKeyframe && first.isPreroll)
        let second = try #require(try demuxer.next(track: 1))
        #expect(second.time == 5_040_000_000 && second.data.count == 31978 && !second.isKeyframe)
    }
}
