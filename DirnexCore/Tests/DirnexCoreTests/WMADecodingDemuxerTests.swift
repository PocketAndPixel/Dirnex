import Foundation
import Testing

@testable import DirnexCore

/// The WMA decoding demuxer (PLAN.md §M44 ▸ Slice 2) over the ASF demuxer: what a player is handed.
@Suite("WMA decoding demuxer")
struct WMADecodingDemuxerTests {
    /// Every packet of `name`'s sound through the decoding demuxer.
    static func packets(_ name: String, from file: ASFFile? = nil) throws -> [MediaPacket] {
        let opened = try WMAFixtures.open(name)
        let (stream, configuration) = (opened.stream, opened.configuration)
        let file = file ?? opened.file
        let track = UInt64(stream.number)
        var demuxer = WMADecodingDemuxer(
            ASFDemuxer(file: file, streams: [stream]),
            decoding: [track: configuration]
        )
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: track) { packets.append(packet) }
        return packets
    }

    static func samples(_ packets: [MediaPacket]) -> [Float] {
        packets.flatMap { packet in packet.data.withUnsafeBytes { Array(
            $0.bindMemory(to: Float.self)
        ) } }
    }

    @Test(
        "each fixture comes out as FFmpeg's samples, timed end to end from two frames in",
        arguments: [
            "lavc-wmav2-44k-32k", "lavc-wmav2-16k-24k", "lavc-wmav1-32k-48k",
            "minted-wmav2-lsp-44k", "minted-wmav2-huffman-22k", "minted-wmav1-lsp-32k",
        ]
    )
    func matchesFFmpeg(name: String) throws {
        let configuration = try WMAFixtures.open(name).configuration
        let packets = try Self.packets(name)
        let format = MediaSampleFormat.Audio.decodedWMA(configuration)
        let clock = MediaSampleClock(sampleRate: format.sampleRate)
        #expect(packets.first?.time == clock.nanoseconds(2 * configuration.frameLength))
        var joins = 0
        for (before, after) in zip(packets, packets.dropFirst()) where before.time + before.duration! != after.time {
            joins += 1
        }
        #expect(joins == 0)
        #expect(packets.allSatisfy { $0.frameCount! * format.channels * 4 == $0.data.count })
        let samples = Self.samples(packets)
        let reference = try WMAFixtures.reference(name)
        #expect(samples.count == reference.count)
        let ratios = WMAFixtures.ratios(samples, reference, channels: configuration.channels)
        #expect(ratios.allSatisfy { $0 > 130 }, "\(ratios)")
    }

    @Test("the decoded format: 32-bit float PCM at the stream's rate and channels")
    func format() throws {
        let configuration = try WMAFixtures.open("lavc-wmav2-16k-24k").configuration
        let format = MediaSampleFormat.Audio.decodedWMA(configuration)
        #expect(format.formatID == MediaSampleFormat.code("lpcm"))
        #expect(format.sampleRate == 16000 && format.channels == 1 && format.framesPerPacket == 1)
        #expect(format.pcm == .init(bitsPerSample: 32, isFloat: true, isBigEndian: false))
    }

    /// FFmpeg's WMA v2 file from the ASF fixtures: 2 s of stereo at 44.1 kHz, one frame to an object, an
    /// object every 46.4 ms stated to the millisecond, and no index.
    @Test("a seek keeps the object holding the target and gives the frames a straight decode does")
    func seek() throws {
        let file = try ASFFixtures.open("lavf-wmav2.wma")
        let stream = try #require(file.streams.first)
        let configuration = try WMAConfiguration(stream: stream)
        var straight = WMADecodingDemuxer(
            ASFDemuxer(file: file, streams: [stream]),
            decoding: [1: configuration]
        )
        var whole: [MediaPacket] = []
        while let packet = try straight.next(track: 1) { whole.append(packet) }

        var demuxer = WMADecodingDemuxer(
            ASFDemuxer(file: file, streams: [stream]),
            decoding: [1: configuration]
        )
        try demuxer.seek(to: 1_000_000_000, keyTrack: nil)
        let first = try #require(try demuxer.next(track: 1))
        // The object at 975 ms holds the target. Its frame and the next settle the decoder and are
        // dropped, so sound starts two frames on, at 1 067.9 ms; a straight decode has that frame at
        // 1 068.1 ms, the half millisecond being the object's stated time.
        let frame = configuration.frameLength
        #expect(abs(first.time - 1_067_900_000) < 200_000)
        let same = try #require(whole.first { abs($0.time - first.time) < 1_000_000 })
        #expect(same.data == first.data)
        #expect(first.data.count == frame * 2 * 4)
        var after = try #require(try demuxer.next(track: 1))
        #expect(after.time == first.time + first.duration!)
        try demuxer.seek(to: 0, keyTrack: nil)
        after = try #require(try demuxer.next(track: 1))
        #expect(after.time == whole[0].time && after.data == whole[0].data)
    }

    @Test("a picture track passes through untouched beside a decoded sound")
    func passThrough() throws {
        let file = try ASFFixtures.open("lavf-wmv2-wmav2.asf")
        let sound = try #require(file.streams.first { $0.isSound })
        let picture = try #require(file.streams.first { $0.isPicture })
        var plain = ASFDemuxer(file: file, streams: file.streams)
        var demuxer = WMADecodingDemuxer(
            ASFDemuxer(file: file, streams: file.streams),
            decoding: [UInt64(sound.number): try WMAConfiguration(stream: sound)]
        )
        var pictures = 0
        while let expected = try plain.next(track: UInt64(picture.number)) {
            let packet = try #require(try demuxer.next(track: UInt64(picture.number)))
            #expect(packet.data == expected.data && packet.time == expected.time)
            pictures += 1
        }
        #expect(pictures == 75)
        var frames = 0
        while let packet = try demuxer.next(track: UInt64(sound.number)) { frames += packet.frameCount! }
        // 65 objects of a frame each, less the two dropped, and the one left at the end: FFmpeg's 65 536.
        #expect(frames == 64 * 1024)
    }

    /// A fixture without noise coding, whose noise position a skipped frame would move for good.
    @Test("an object that does not decode gives nothing, and the sound after it keeps its time")
    func failure() throws {
        let name = "lavc-wmav2-48k-64k"
        let opened = try WMAFixtures.open(name)
        let (file, stream, configuration) = (opened.file, opened.stream, opened.configuration)
        var demuxer = WMADecodingDemuxer(
            SpoilingDemuxer(base: ASFDemuxer(file: file, streams: [stream]), spoiled: 4),
            decoding: [1: configuration]
        )
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: 1) { packets.append(packet) }
        let whole = try Self.packets(name)
        #expect(packets.count < whole.count)
        let last = try #require(packets.last)
        // Timed again from the next object's stated millisecond.
        #expect(abs(last.time - whole.last!.time) < 1_000_000)
        #expect(last.data == whole.last!.data)
    }
}

/// A demuxer whose `spoiled`th object is all ones: bits no WMA packet holds.
private struct SpoilingDemuxer: MediaDemuxing {
    var base: ASFDemuxer
    let spoiled: Int
    var count = 0

    mutating func next(track: UInt64) throws -> MediaPacket? {
        guard let packet = try base.next(track: track) else { return nil }
        count += 1
        guard count == spoiled else { return packet }
        return MediaPacket(
            track: packet.track,
            time: packet.time,
            duration: packet.duration,
            data: Data(repeating: 0xFF, count: packet.data.count),
            isKeyframe: true,
            frameCount: nil,
            isPreroll: false
        )
    }

    mutating func seek(to nanoseconds: Int64, keyTrack: UInt64?) throws {
        try base.seek(to: nanoseconds, keyTrack: keyTrack)
    }

    mutating func takeRead(track: UInt64) -> [MediaPacket] {
        base.takeRead(track: track)
    }
}

/// Where the two Windows Media samples are, from `DIRNEX_ASF_SAMPLES`: a folder holding
/// `sample-1440p.wmv` and `sample-1440p.asf`. Unset, the suite does not run.
enum ASFSamples {
    static let folder = ProcessInfo.processInfo.environment["DIRNEX_ASF_SAMPLES"]

    static func url(_ name: String) -> URL? {
        folder.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
    }
}

/// The decoder against the WMA in the two samples on this Mac (PLAN.md §M44 ▸ Slice 2). Both are
/// encoded by Microsoft's tools, and the WMV sample's uses the reservoir and five block lengths, which
/// FFmpeg's encoder never writes. Both are digital silence: FFmpeg 9.1's decode (2026-12-09) peaks at
/// 0, so what this holds is the superframes' and frames' layout, against FFmpeg's sample counts.
@Suite(
    "WMA decoder, the samples",
    .enabled(if: ASFSamples.folder != nil, "needs DIRNEX_ASF_SAMPLES")
)
struct WMASampleTests {
    @Test(
        "every packet decodes, to FFmpeg's count of samples",
        arguments: [("sample-1440p.wmv", 2_371_584, 145), ("sample-1440p.asf", 2_578_432, 1260)]
    )
    func samples(name: String, frames: Int, objects: Int) throws {
        let url = try #require(ASFSamples.url(name))
        let file = try ASFFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.isSound })
        let configuration = try WMAConfiguration(stream: stream)
        var decoder = WMADecoder(configuration)
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var count = 0, failures = 0, objectCount = 0, peak: Float = 0
        while let object = try demuxer.next(track: UInt64(stream.number)) {
            let decoded = decoder.decode(object.data)
            count += decoded.samples.count
            failures += decoded.failures
            objectCount += 1
            peak = decoded.samples.reduce(peak) { max($0, abs($1)) }
        }
        count += decoder.remainder().count - 2 * configuration.frameLength * configuration.channels
        #expect(objectCount == objects && failures == 0)
        #expect(count == frames * configuration.channels)
        #expect(peak == 0)
    }
}
