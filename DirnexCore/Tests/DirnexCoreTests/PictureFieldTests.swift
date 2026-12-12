import Foundation
import Testing

@testable import DirnexCore

/// Interlaced MPEG-2 (PLAN.md §M42 ▸ Deinterlacing): which tracks may hold fields, what each picture
/// says of its own, and Matroska's own statement of them.
@Suite("Picture fields in MPEG-2")
struct PictureFieldTests {
    /// A picture header and its coding extension (ISO/IEC 13818-2 §6.2.3.1): `structure` 3 for a frame,
    /// 1 and 2 for a top and a bottom field picture.
    private func mpeg2Picture(structure: Int = 3, topFirst: Bool = true, progressive: Bool = false) -> Data {
        var coding = GolombBitWriter()
        coding.write(8, bits: 4)
        coding.write(0xFFFF, bits: 16)
        coding.write(0, bits: 2)
        coding.write(structure, bits: 2)
        coding.flag(topFirst)
        coding.flag(progressive)
        coding.write(0, bits: 5)
        coding.flag(progressive)
        coding.flag(progressive)
        coding.flag(false)
        return MPEGVideoFormatTests.picture + Data([0, 0, 1, 0xB5] + coding.bytes)
    }

    private func mpeg2Reader() throws -> PictureFieldReader {
        try #require(PictureFieldReader(.init(
            codec: MediaSampleFormat.code("mp2v"),
            width: 720,
            height: 576,
            interlacing: .init()
        )))
    }

    @Test("an MPEG-2 picture says whether it is interlaced, and which field comes first")
    func mpeg2Pictures() throws {
        var reader = try mpeg2Reader()
        let headers = MPEGVideoFormatTests.mpeg2Headers()
        #expect(reader.scan(headers + mpeg2Picture()) == .interlaced(topFieldFirst: true))
        #expect(reader.scan(mpeg2Picture(topFirst: false)) == .interlaced(topFieldFirst: false))
        #expect(reader.scan(mpeg2Picture(progressive: true)) == .progressive)
        // Two field pictures in one packet: the first says which field leads.
        let fields = mpeg2Picture(structure: 2, topFirst: false) + Data(repeating: 0x55, count: 40)
            + mpeg2Picture(structure: 1, topFirst: false)
        #expect(reader.scan(fields) == .interlaced(topFieldFirst: false))
        #expect(
            reader.scan(mpeg2Picture(structure: 1, topFirst: false)) == .interlaced(
                topFieldFirst: true
            )
        )
        // MPEG-1 has no coding extension.
        #expect(
            reader.scan(MPEGVideoFormatTests.picture + MPEGVideoFormatTests.picture) == .progressive
        )
    }

    @Test(
        "a progressive MPEG-2 sequence makes every picture progressive, until another says otherwise"
    )
    func mpeg2ProgressiveSequence() throws {
        var reader = try mpeg2Reader()
        #expect(
            reader.scan(MPEGVideoFormatTests.mpeg2Headers(progressive: true) + mpeg2Picture()) == .progressive
        )
        #expect(
            reader.scan(mpeg2Picture()) == .progressive,
            "a picture with no sequence header keeps the last"
        )
        #expect(
            reader.scan(MPEGVideoFormatTests.mpeg2Headers() + mpeg2Picture()) == .interlaced(
                topFieldFirst: true
            )
        )
    }

    @Test("an MPEG-2 track may be interlaced unless its sequence or the file says it is progressive")
    func mpeg2Tracks() throws {
        func interlacing(
            _ headers: Data,
            codec: String = "V_MPEG2",
            _ configure: (inout MatroskaTrack.Video) -> Void = { _ in }
        ) -> MediaSampleFormat.Interlacing?? {
            var track = MatroskaTrack()
            track.number = 1
            track.kind = .video
            track.codecID = codec
            track.codecPrivate = headers
            var video = MatroskaTrack.Video(pixelWidth: 720, pixelHeight: 576)
            configure(&video)
            track.video = video
            guard case let .video(format)? = track.sampleFormat(firstFrame: nil) else { return nil }
            return .some(format.interlacing)
        }
        #expect(interlacing(MPEGVideoFormatTests.mpeg2Headers()) == .some(.init()))
        #expect(interlacing(MPEGVideoFormatTests.mpeg2Headers(progressive: true)) == .some(nil))
        #expect(
            interlacing(MPEGVideoFormatTests.mpeg2Headers()) { $0.flagInterlaced = 2 } == .some(nil)
        )
        #expect(interlacing(MPEGVideoFormatTests.mpeg2Headers()) { $0.fieldOrder = 6 }
            == .some(.init(statedTopFieldFirst: false)))
        #expect(interlacing(MPEGVideoFormatTests.mpeg2Headers(), codec: "V_MPEG1") == .some(nil))
        #expect(
            PictureFieldReader(.init(codec: MediaSampleFormat.code("mp2v"), width: 720, height: 576)) == nil
        )
    }

    @Test("Matroska's FlagInterlaced and FieldOrder are read, and the order shown is the one named")
    func matroskaElements() throws {
        let file = try MatroskaFile(source: MKV.file([
            MKV.tracks([MKV.track(1, type: 1, codec: "V_MPEG2", [
                MKV.video(
                    width: 720,
                    height: 576,
                    [EBMLWriter.uint(0x9A, 1), EBMLWriter.uint(0x9D, 9)]
                )
            ])])
        ]))
        let video = try #require(file.tracks.first?.video)
        #expect(video.flagInterlaced == 1)
        #expect(video.fieldOrder == 9)
        #expect(video.statedTopFieldFirst == false, "9 is stored top first and shown bottom first")
        let orders: [UInt64?: Bool?] = [1: true, 6: false, 14: true, 0: nil, 2: nil, nil: nil]
        for (order, topFirst) in orders {
            #expect(MatroskaTrack.Video(fieldOrder: order).statedTopFieldFirst == topFirst)
        }
    }
}
