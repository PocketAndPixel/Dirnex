import Foundation
import Testing

@testable import DirnexCore
@testable import VC1Video

/// The core's MS-MPEG-4 v3 decoder as the player meets it (PLAN.md §M45 ▸ Slice 2): an AVI or ASF
/// track's format, and its packets through the core's demuxers. What the pictures hold is
/// `MSMPEG4DecoderTests`'s business; this checks they come through whole and in order.
@Suite("MS-MPEG-4 decoder for the player")
struct MSMPEG4VisualDecoderTests {
    /// The names FFmpeg reads as MS-MPEG-4 v3, probed with `ffprobe` on a fixture retagged with each.
    static let tags = [
        "MP43", "DIV3", "DIV4", "DIV5", "DIV6", "MPG3", "DVX3", "AP41", "COL0", "COL1", "3IVD",
        "div3"
    ]

    @Test(
        "the AVI names FFmpeg reads as MS-MPEG-4 v3 are its, and the card names them alike",
        arguments: tags
    )
    func tag(_ tag: String) {
        #expect(AVIVideoCodec(compression: tag) == .msmpeg4v3)
        #expect(MediaCodecName.name(windowsVideoCode: tag) == "MPEG-4 v3")
    }

    @Test("versions 1 and 2 are not, nor is DivX's MPEG-4 Part 2")
    func otherVersions() {
        for tag in ["MP42", "DIV2", "MP41", "MPG4"] {
            #expect(AVIVideoCodec(compression: tag) == .other, "\(tag)")
        }
        #expect(AVIVideoCodec(compression: "DIVX") == .mpeg4)
    }

    @Test("it takes MS-MPEG-4 v3 of a size the decoder takes, and nothing else")
    func whatItDecodes() {
        let format = MediaSampleFormat.Video(
            codec: MSMPEG4VisualDecoder.codec,
            width: 112,
            height: 80
        )
        #expect(MSMPEG4VisualDecoder.decodes(format))
        #expect(MSMPEG4VisualDecoder(format) != nil)
        var other = format
        other.codec = MediaSampleFormat.code("WMV3")
        var sizeless = format
        sizeless.width = 0
        var tall = format
        tall.height = 8193
        for refused in [other, sizeless, tall] {
            #expect(!MSMPEG4VisualDecoder.decodes(refused))
            #expect(MSMPEG4VisualDecoder(refused) == nil)
        }
    }

    /// The fixture's packets and format, through the demuxer the player uses for `container`.
    static func demuxed(_ container: String) throws -> (MediaSampleFormat.Video, [MediaPacket]) {
        let url = try #require(
            Bundle.module.url(
                forResource: "ffmpeg-p-112x80-q4",
                withExtension: container,
                subdirectory: "Fixtures/MSMPEG4"
            )
        )
        var packets: [MediaPacket] = []
        let format: MediaSampleFormat?
        if container == "avi" {
            let file = try AVIFile(source: FileByteSource(url: url))
            let stream = try #require(file.streams.first { $0.kind == .video })
            #expect(stream.videoCodec == .msmpeg4v3)
            let index = try file.index()
            format = stream.sampleFormat(firstFrame: nil)
            var demuxer = try AVIDemuxer(file: file, index: index, streams: [stream])
            while let packet = try demuxer.next(track: UInt64(stream.number)) {
                packets.append(packet)
            }
        } else {
            let file = try ASFFile(source: FileByteSource(url: url))
            let stream = try #require(file.streams.first { $0.isPicture })
            format = stream.sampleFormat(firstFrame: nil)
            var demuxer = ASFDemuxer(file: file, streams: [stream])
            while let packet = try demuxer.next(track: UInt64(stream.number)) {
                packets.append(packet)
            }
        }
        guard case let .video(video)? = format else {
            Issue.record("no picture format")
            throw CancellationError()
        }
        return (video, packets)
    }

    @Test(
        "an AVI's and an ASF's every picture comes through, in order, within M43's bar of FFmpeg's",
        arguments: ["avi", "asf"]
    )
    func throughTheDemuxer(container: String) throws {
        let (format, packets) = try Self.demuxed(container)
        #expect(
            format.codec == MSMPEG4VisualDecoder.codec && format.width == 112 && format.height == 80
        )
        #expect(MSMPEG4VisualDecoder.decodes(format))
        let decoder = try #require(MSMPEG4VisualDecoder(format))
        #expect(
            decoder.colour == MediaSampleFormat.VideoColour.resolved(nil, width: 112, height: 80)
        )
        let reference = try MSMPEG4Stream("ffmpeg-p-112x80-q4").reference()
        #expect(packets.count == reference.count)
        #expect(packets.map(\.isKeyframe) == [true] + Array(repeating: false, count: 11))
        #expect(zip(packets, packets.dropFirst()).allSatisfy { $0.time < $1.time })
        for (index, (packet, theirs)) in zip(packets, reference).enumerated() {
            let picture = try #require(decoder.decode(packet), "picture \(index)")
            let distance = MPEG4DecoderTests.Distance(
                planes: [
                    (picture.luma, theirs.luma),
                    (picture.cb, theirs.cb),
                    (picture.cr, theirs.cr)
                ]
            )
            #expect(distance.decibels >= 50 && distance.largest <= 3, "picture \(index)")
        }
        #expect(decoder.damagedPictures == 0)
    }

    @Test("a chunk is a key picture when its first two bits are 0, and an empty one is not")
    func keyframes() throws {
        let url = try #require(
            Bundle.module.url(
                forResource: "ffmpeg-p-50x38-q9",
                withExtension: "avi",
                subdirectory: "Fixtures/MSMPEG4"
            )
        )
        let file = try AVIFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.kind == .video })
        let entries = try file.index().entries(stream.number)
        let looks = try entries.map { stream.looksLikeKeyframe(try file.read($0)) }
        #expect(looks == entries.map(\.isKeyframe))
        #expect(looks.filter(\.self).count == 2)
        #expect(!stream.looksLikeKeyframe(Data()))
    }

    @Test("a seek starts again at the key picture before, and the pictures go on from there")
    func seek() throws {
        let url = try #require(
            Bundle.module.url(
                forResource: "ffmpeg-p-50x38-q9",
                withExtension: "avi",
                subdirectory: "Fixtures/MSMPEG4"
            )
        )
        let file = try AVIFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.kind == .video })
        var demuxer = try AVIDemuxer(file: file, index: file.index(), streams: [stream])
        let track = UInt64(stream.number)
        let first = try #require(try demuxer.next(track: track))
        // The seventh picture of ten, in a group of five: the demuxer starts at the sixth.
        let tick = try #require(first.duration)
        demuxer.seek(to: 6 * tick)
        var after: [MediaPacket] = []
        while let packet = try demuxer.next(track: track) {
            after.append(packet)
        }
        #expect(after.count == 5)
        #expect(after.map(\.isKeyframe) == [true, false, false, false, false])
        #expect(after.map(\.isPreroll) == [true, false, false, false, false])
        let format = MediaSampleFormat.Video(
            codec: MSMPEG4VisualDecoder.codec,
            width: 50,
            height: 38
        )
        let decoder = try #require(MSMPEG4VisualDecoder(format))
        let reference = try MSMPEG4Stream("ffmpeg-p-50x38-q9").reference()
        for (offset, packet) in after.enumerated() {
            let picture = try #require(decoder.decode(packet), "picture \(5 + offset)")
            let theirs = reference[5 + offset]
            let distance = MPEG4DecoderTests.Distance(
                planes: [
                    (picture.luma, theirs.luma),
                    (picture.cb, theirs.cb),
                    (picture.cr, theirs.cr)
                ]
            )
            #expect(distance.decibels >= 50 && distance.largest <= 3, "picture \(5 + offset)")
        }
        // A P-picture with no key picture before it, as after a seek past one, makes no picture.
        decoder.reset()
        #expect(decoder.decode(after[1]) == nil)
    }
}
