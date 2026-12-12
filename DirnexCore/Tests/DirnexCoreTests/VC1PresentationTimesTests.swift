import Foundation
import Testing

@testable import DirnexCore
@testable import VC1Video

/// WMV3 pictures timed as they are shown (PLAN.md §M44 ▸ Slice 5, app pass): which frames are B- and
/// BI-pictures, the times handed out again, and FFmpeg's muxer's files of `b-main-modes` five times and
/// `b-main-bi` once, decoded in their order and shown in FFmpeg's.
@Suite("VC-1 presentation times")
struct VC1PresentationTimesTests {
    static let streams = [
        "b-main-modes",
        "b-main-bi",
        "b-main-dquant",
        "b-main-narrow",
        "b-main-odd"
    ]

    /// The format an ASF stream holding `stream` gives.
    static func format(_ stream: VC1RCVStream) -> MediaSampleFormat {
        .video(.init(
            codec: VC1VisualDecoder.codec,
            width: stream.width,
            height: stream.height,
            atoms: [VC1VisualDecoder.sequenceAtom: Data(stream.configuration)]
        ))
    }

    /// `stream`'s frames as packets, frame `index` timed `time(index)` in milliseconds.
    static func packets(_ stream: VC1RCVStream, time: (Int) -> Int) -> [MediaPacket] {
        stream.frames.indices.map { index in
            MediaPacket(
                track: 1,
                time: Int64(time(index)) * 1_000_000,
                duration: 40_000_000,
                data: Data(stream.frames[index]),
                isKeyframe: false,
                frameCount: nil,
                isPreroll: false
            )
        }
    }

    static func retimed(_ packets: [MediaPacket], _ times: inout VC1PresentationTimes) -> [
        MediaPacket
    ] {
        packets.flatMap { times.push($0, target: nil) } + times.flush(target: nil)
    }

    @Test("PTYPE alone says which frames are B- and BI-pictures, as the whole header does")
    func bidirectional() throws {
        var seen = Set<Bool>()
        for name in Self.streams + ["p-main-modes"] {
            let stream = try VC1Fixtures.stream(name)
            let sequence = try #require(
                VC1Sequence(
                    width: stream.width,
                    height: stream.height,
                    configuration: stream.configuration
                )
            )
            for (index, frame) in stream.frames.enumerated() {
                let kind = frame.withUnsafeBytes { raw in
                    let reader = VC1BitReader(raw)
                    defer { reader.free() }
                    return VC1PictureHeader.kind(of: reader, sequence: sequence)
                }
                let expected = kind == .bidirectional || kind == .bidirectionalIntra
                #expect(sequence.isBidirectional(frame) == expected, "\(name) frame \(index)")
                #expect(sequence.isBidirectional(Data(frame)) == expected, "\(name) frame \(index)")
                seen.insert(expected)
            }
            #expect(!sequence.isBidirectional([UInt8]([0])), "a skipped picture")
            #expect(!sequence.isBidirectional([UInt8]()), "a skipped picture")
        }
        #expect(seen == [true, false])
        // The fields before PTYPE that a sequence may add, each reached.
        let sequences = try Self.streams.map { name in
            let stream = try VC1Fixtures.stream(name)
            return try #require(
                VC1Sequence(
                    width: stream.width,
                    height: stream.height,
                    configuration: stream.configuration
                )
            )
        }
        #expect(sequences.contains { $0.frameInterpolation })
        #expect(sequences.contains { $0.rangeReduction })
        #expect(sequences.contains { !$0.frameInterpolation && !$0.rangeReduction })
    }

    @Test(
        "times rising as the frames are stored are handed out as they are shown, in decoding order"
    )
    func storedOrder() throws {
        for name in Self.streams {
            let stream = try VC1Fixtures.stream(name)
            var times = try #require(VC1PresentationTimes(Self.format(stream)))
            let packets = Self.packets(stream) { 40 * $0 }
            let out = Self.retimed(packets, &times)
            #expect(out.map(\.data) == packets.map(\.data), "\(name)")
            #expect(out.map(\.time) == stream.times.map { Int64($0) * 1_000_000 }, "\(name)")
        }
    }

    @Test("a file that times each frame as it is shown keeps its times")
    func shownOrder() throws {
        for name in Self.streams {
            let stream = try VC1Fixtures.stream(name)
            var times = try #require(VC1PresentationTimes(Self.format(stream)))
            let packets = Self.packets(stream) { stream.times[$0] }
            #expect(Self.retimed(packets, &times) == packets, "\(name)")
        }
    }

    @Test("after a reset the B-picture before the second anchor is let go, its time with it")
    func afterReset() throws {
        let stream = try VC1Fixtures.stream("b-main-modes")
        var times = try #require(VC1PresentationTimes(Self.format(stream)))
        let packets = Self.packets(stream) { 40 * $0 }
        _ = packets.prefix(6).flatMap { times.push($0, target: nil) }
        times.reset()
        // Frame 12 is a key picture, shown at 520 ms after frame 13, a B-picture leaning on frame 10.
        var out = packets[12...].flatMap { times.push($0, target: 520_000_000) }
        out += times.flush(target: 520_000_000)
        #expect(out.map(\.data) == [12, 14, 15].map { Data(stream.frames[$0]) })
        #expect(out.map { $0.time / 1_000_000 } == [520, 600, 560])
        #expect(out.map(\.isPreroll) == [false, false, false])
        times.reset()
        let early = packets[12...].flatMap { times.push($0, target: 530_000_000) }
        #expect(early.first?.isPreroll == true && early.first?.time == 520_000_000)
    }

    @Test("a sequence with no B-pictures, or another codec, keeps the file's times")
    func notRetimed() throws {
        let stream = try VC1Fixtures.stream("p-main-modes")
        #expect(VC1PresentationTimes(Self.format(stream)) == nil)
        #expect(VC1PresentationTimes(nil) == nil)
        let other = MediaSampleFormat.video(.init(
            codec: MediaSampleFormat.code("WMV2"),
            width: 96,
            height: 64,
            atoms: [
                VC1VisualDecoder.sequenceAtom: Data(
                    try VC1Fixtures.stream("b-main-modes").configuration
                )
            ]
        ))
        #expect(VC1PresentationTimes(other) == nil)
    }

    /// FFmpeg's ASF files of B-pictures, the stream each holds, and how many times over: `b-main-bi`'s
    /// RANGERED puts RANGEREDFRM before PTYPE in every frame (PLAN.md §M44 ▸ Slice 5, app pass).
    static let asfFiles = [
        ("lavf-wmv3-b.wmv", "b-main-modes", 5),
        ("lavf-wmv3-bi.wmv", "b-main-bi", 1)
    ]

    @Test(
        "FFmpeg's ASF of B-pictures: its objects in their order, each timed as it is shown",
        arguments: asfFiles
    )
    func asfObjects(name: String, streamName: String, repeats: Int) throws {
        let file = try ASFFixtures.open(name)
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let objects = try ASFFixtures.objects(file, &demuxer)
        let expected = try ASFFixtures.ffmpegObjects(name)
        let shown = try VC1Fixtures.stream(streamName).times
        let count = shown.count * repeats
        #expect(
            expected.map(\.milliseconds) == (0..<count).map { Int64(40 * $0) },
            "stored in rising order"
        )
        #expect(objects.map(\.md5) == expected.map(\.md5))
        #expect(objects.map(\.isKeyframe) == expected.map(\.isKeyframe))
        let wanted: [Int64] = (0..<count).map { index -> Int64 in Int64(
            40 * shown.count * (index / shown.count) + shown[index % shown.count]
        ) }
        #expect(objects.map(\.milliseconds) == wanted)
    }

    @Test(
        "FFmpeg's ASF of B-pictures decodes in the file's order to FFmpeg's pictures in time order",
        arguments: asfFiles
    )
    func asfPictures(name: String, streamName: String, repeats: Int) throws {
        let file = try ASFFixtures.open(name)
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let stream = try #require(file.streams.first)
        guard case let .video(format)? = stream.sampleFormat(firstFrame: nil) else {
            Issue.record("no picture format")
            return
        }
        let decoder = try #require(VC1VisualDecoder(format))
        var pictures: [(time: Int64, picture: VC1VisualDecoder.Picture)] = []
        while let packet = try demuxer.next(track: UInt64(stream.number)) {
            let picture = try #require(decoder.decode(packet), "\(packet.time)")
            pictures.append((packet.time, picture))
        }
        #expect(decoder.damagedPictures == 0)
        pictures.sort { $0.time < $1.time }
        let reference = try VC1Fixtures.reference(
            streamName,
            width: format.width,
            height: format.height
        )
        try #require(pictures.count == repeats * reference.count)
        for (index, shown) in pictures.enumerated() {
            let wanted = reference[index % reference.count]
            #expect(shown.time == Int64(index) * 40_000_000)
            #expect(
                shown.picture.luma == wanted.luma && shown.picture.cb == wanted.cb
                    && shown.picture.cr == wanted.cr,
                "picture \(index)"
            )
        }
    }

    @Test(
        "a seek starts at the key picture the index names, its B-picture let go, the rest timed as shown"
    )
    func asfSeek() throws {
        let file = try ASFFixtures.open("lavf-wmv3-b.wmv")
        var demuxer = ASFDemuxer(file: file, streams: file.streams)
        let shown = try VC1Fixtures.stream("b-main-modes").times
        _ = try demuxer.next(track: 1)
        // The index names the packet of the key picture stored at 1.76 s, frame 44, which is shown at
        // 1.8 s. Frame 45, a B-picture shown before it, leans on the anchor before it.
        try demuxer.seek(to: 2_000_000_000, keyTrack: 1)
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: 1) {
            packets.append(packet)
        }
        let frames = [44] + Array(46..<80)
        let wanted: [Int64] = frames.map { index -> Int64 in
            Int64(640 * (index / 16) + shown[index % 16]) * 1_000_000
        }
        #expect(packets.map(\.time) == wanted)
        #expect(packets.map(\.isPreroll) == wanted.map { $0 < 2_000_000_000 })
        #expect(packets.first?.isKeyframe == true)
        let reference = try Self.packets(try VC1Fixtures.stream("b-main-modes")) { $0 }
        #expect(packets.map(\.data) == frames.map { reference[$0 % 16].data })
    }
}
