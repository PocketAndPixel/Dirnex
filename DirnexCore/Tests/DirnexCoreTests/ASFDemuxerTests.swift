import Foundation
import Testing

@testable import DirnexCore

/// The demuxer against FFmpeg's reading of each fixture (PLAN.md §M44 ▸ Slice 1): every object of
/// every stream, with its time, size, key flag and MD5.
@Suite("ASF demuxer")
struct ASFDemuxerTests {
    @Test(
        "every object matches FFmpeg's",
        arguments: [
            "lavf-wmv2-wmav2.asf",
            "lavf-wmav2.wma",
            "lavf-mpeg4-mp3.asf",
            "minted-features.asf"
        ]
    )
    func objects(name: String) throws {
        let file = try ASFFixtures.open(name)
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let expected = try ASFFixtures.ffmpegObjects(name)
        let objects = try ASFFixtures.objects(file, &demuxer)
        #expect(objects.count == expected.count)
        for (object, wanted) in zip(objects, expected) where object != wanted {
            Issue.record("\(object) where FFmpeg has \(wanted)")
            break
        }
    }

    @Test("the minted file: compressed objects, an unscrambled one, and a payload into the padding")
    func mintedObjects() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let compressed = try (0..<3).compactMap { _ in try demuxer.next(track: 4) }
        #expect(compressed.map(\.time) == [0, 25_000_000, 50_000_000])
        #expect(compressed.map(\.data.count) == [5, 5, 3])
        let scrambled = try #require(try demuxer.next(track: 3))
        #expect(scrambled.data != Data((0..<16).map { UInt8((90 + $0 * 7) & 0xFF) }), "reordered")
        let sounds = try [demuxer.next(track: 2), demuxer.next(track: 2)].compactMap(\.self)
        #expect(sounds.map(\.data.count) == [16, 14])
        let picture = try #require(try demuxer.next(track: 1))
        #expect(picture.data.count == 59, "30 bytes in one packet, 29 in the next")
        #expect(picture.duration == 40_000_000, "from the sample duration extension")
    }

    @Test(
        "unscrambling puts chunk r + c × (packet ÷ chunk) at chunk k, with r = k ÷ span, c = k mod span"
    )
    func unscramble() {
        let data = Data((0..<16).map(UInt8.init))
        let spread = ASFStream.Spread(span: 2, packetLength: 8, chunkLength: 4)
        let chunks = [0, 2, 1, 3].flatMap { Array(UInt8($0 * 4)..<UInt8($0 * 4 + 4)) }
        #expect(ASFDemuxer.unscramble(data, spread) == Data(chunks))
        #expect(ASFDemuxer.unscramble(data.prefix(12), spread) == data.prefix(12), "another size")
    }

    @Test("a seek by the index: pictures from the key frame before as preroll")
    func seekByIndex() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        try demuxer.seek(to: 100_000_000, keyTrack: 1)
        let picture = try #require(try demuxer.next(track: 1))
        #expect(picture.time == 80_000_000 && picture.isKeyframe && picture.isPreroll)
        #expect(try demuxer.next(track: 2) == nil, "no sound after packet 4")
        try demuxer.seek(to: 90_000_000, keyTrack: 1)
        let first = try #require(try demuxer.next(track: 1))
        #expect(first.time == 0 && first.isPreroll, "entry 21 names packet 0")
        try demuxer.seek(to: 0, keyTrack: 1)
        #expect(try demuxer.next(track: 1)?.isPreroll == false)
    }

    @Test("a seek in FFmpeg's WMV2 file starts at the key picture its index names")
    func seekInGenerated() throws {
        let name = "lavf-wmv2-wmav2.asf"
        let file = try ASFFixtures.open(name)
        let expected = try ASFFixtures.ffmpegObjects(name).filter { $0.stream == 1 }
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        try demuxer.seek(to: 2_500_000_000, keyTrack: 1)
        var pictures: [MediaPacket] = []
        while let picture = try demuxer.next(track: 1) {
            pictures.append(picture)
        }
        let first = try #require(pictures.first)
        #expect(first.time == 1_046_000_000 && first.isKeyframe, "entry 5 names packet 25")
        let between = expected.filter { (1046..<2500).contains($0.milliseconds) }
        #expect(pictures.filter(\.isPreroll).count == between.count)
        let shown = pictures.filter { !$0.isPreroll }.map(ASFFixtures.Object.init)
        #expect(shown == expected.filter { $0.milliseconds >= 2500 })
    }

    @Test("a seek with no index walks the packets, and sound before the target is not given")
    func seekByWalking() throws {
        let name = "lavf-wmav2.wma"
        let file = try ASFFixtures.open(name)
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        try demuxer.seek(to: 1_000_000_000, keyTrack: nil)
        var objects: [ASFFixtures.Object] = []
        while let packet = try demuxer.next(track: 1) {
            objects.append(.init(packet))
        }
        let expected = try ASFFixtures.ffmpegObjects(name).filter { $0.milliseconds >= 1000 }
        #expect(objects == expected)
    }

    @Test("a file cut short gives every object it holds whole, and drops the one cut")
    func cutShort() throws {
        let whole = try ASFFixtures.data("minted-features.asf")
        let headerSize = Int(RIFFBytes.uint64(whole, at: 16))
        // Into the second packet, where the first picture's second piece is.
        let file = try ASFFile(source: DataByteSource(whole.prefix(headerSize + 50 + 120 + 30)))
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        #expect(try demuxer.next(track: 1) == nil)
        #expect(try demuxer.next(track: 2)?.data.count == 16)
    }

    @Test("a stream not asked for gives nothing, and its payloads are passed over")
    func onlyTheStreamsAsked() throws {
        let file = try ASFFixtures.open("lavf-wmv2-wmav2.asf")
        var demuxer = ASFDemuxer(file: file, streams: [file.streams[1]])
        #expect(try demuxer.next(track: 1) == nil)
        #expect(try demuxer.next(track: 2) != nil)
    }
}
