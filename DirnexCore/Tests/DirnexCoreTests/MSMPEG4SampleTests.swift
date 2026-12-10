import Foundation
import Testing

@testable import DirnexCore
@testable import VC1Video

/// The MS-MPEG-4 v3 decoder against FFmpeg on the ASF sample on this Mac (PLAN.md §M45 ▸ Slices 1 and
/// 2): a stream at 1920 × 1280 as Microsoft's encoder wrote it, 112 key pictures and 1 232 P-pictures in
/// groups of 12. Its key pictures are of one slice, DC table 1 and no AC prediction, and its P-pictures
/// take the skip flag, vector table 1 and rounding in turns, as FFmpeg's encoder writes them, so what
/// the sample adds over the fixtures is its size and its encoder. It runs only with
/// `DIRNEX_ASF_SAMPLES` naming the samples' folder and FFmpeg installed, and nothing of the sample is in
/// the repository.
///
/// The packets come through the core's ASF reader, as the player takes them. FFmpeg's inverse transform
/// is not the decoder's, so the pictures are held to M43's bar (`MPEG4DecoderTests.Distance`) rather
/// than to every byte.
@Suite(
    "MS-MPEG-4 decoder, the ASF sample",
    .enabled(
        if: ASFSamples.folder != nil && MPEG4Film.ffmpeg != nil,
        "needs DIRNEX_ASF_SAMPLES and FFmpeg"
    )
)
struct MSMPEG4SampleTests {
    @Test("every key picture is within M43's bar of FFmpeg's")
    func keyPictures() throws {
        let url = try #require(ASFSamples.url("sample-1440p.asf"))
        let file = try ASFFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.isPicture })
        let video = try #require(stream.video)
        let decoder = try #require(MSMPEG4Decoder(width: video.width, height: video.height))
        let reference = try VC1Reference(url, width: video.width, height: video.height)
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var count = 0
        var worst = MPEG4DecoderTests.Distance(planes: [])
        while let packet = try demuxer.next(track: UInt64(stream.number)) {
            guard packet.isKeyframe else { continue }
            let picture = try #require(
                decoder.decode([UInt8](packet.data)),
                "key picture \(count) decoded nothing"
            )
            let theirs = try #require(try reference.next(), "FFmpeg gave fewer key pictures")
            let distance = MPEG4DecoderTests.Distance(picture, theirs)
            #expect(
                distance.decibels >= 50 && distance.largest <= 3,
                "key picture \(count): \(distance.decibels) dB, \(distance.largest)"
            )
            worst.decibels = min(worst.decibels, distance.decibels)
            worst.largest = max(worst.largest, distance.largest)
            count += 1
        }
        #expect(count == 112)
        #expect(try reference.next() == nil, "FFmpeg gave more key pictures")
        #expect(decoder.damagedPictures == 0)
        print(
            "MS-MPEG-4 sample: \(count) key pictures, worst \(worst.decibels) dB, \(worst.largest)"
        )
    }

    /// Every picture, the P-pictures among them (PLAN.md §M45 ▸ Slice 2). A P-picture carries the
    /// transform's difference on to the next key picture, so its largest difference grows through a
    /// group (docs/MSMPEG4-VIDEO.md ▸ Tests). FFmpeg's integer transform, decoding the same file,
    /// shows how far: the decoder keeps 50 dB everywhere, and its largest difference is at most one
    /// more than that transform's against FFmpeg's default one.
    @Test("every picture keeps 50 dB, and parts from FFmpeg's about as its own transforms part")
    func allPictures() throws {
        let url = try #require(ASFSamples.url("sample-1440p.asf"))
        let file = try ASFFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.isPicture })
        let video = try #require(stream.video)
        let decoder = try #require(MSMPEG4Decoder(width: video.width, height: video.height))
        let reference = try VC1Reference(
            url,
            width: video.width,
            height: video.height,
            keyOnly: false
        )
        let integer = try VC1Reference(
            url,
            width: video.width,
            height: video.height,
            keyOnly: false,
            idct: "int"
        )
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var count = 0, keys = 0
        var worst = MPEG4DecoderTests.Distance(planes: [])
        var theirLargest = 0
        while let packet = try demuxer.next(track: UInt64(stream.number)) {
            let picture = try #require(decoder.decode([UInt8](packet.data)), "picture \(count)")
            let theirs = try #require(try reference.next(), "FFmpeg gave fewer pictures")
            let other = try #require(try integer.next(), "FFmpeg gave fewer pictures")
            let distance = MPEG4DecoderTests.Distance(picture, theirs)
            #expect(distance.decibels >= 50, "picture \(count): \(distance.decibels) dB")
            if distance.decibels < worst.decibels { worst.decibels = distance.decibels }
            worst.largest = max(worst.largest, distance.largest)
            theirLargest = max(theirLargest, MPEG4DecoderTests.Distance(other, theirs).largest)
            if packet.isKeyframe { keys += 1 }
            count += 1
        }
        #expect(count == 1344 && keys == 112)
        #expect(try reference.next() == nil, "FFmpeg gave more pictures")
        #expect(decoder.damagedPictures == 0)
        #expect(
            worst.largest <= theirLargest + 1,
            "largest \(worst.largest) against the integer transform's \(theirLargest)"
        )
        print(
            "MS-MPEG-4 sample: \(count) pictures, worst \(worst.decibels) dB, largest \(worst.largest)"
                + " (the integer transform's \(theirLargest))"
        )
    }
}

extension MPEG4DecoderTests.Distance {
    init(_ lhs: VC1Picture, _ rhs: VC1Picture) {
        self.init(planes: [(lhs.luma, rhs.luma), (lhs.cb, rhs.cb), (lhs.cr, rhs.cr)])
    }
}
