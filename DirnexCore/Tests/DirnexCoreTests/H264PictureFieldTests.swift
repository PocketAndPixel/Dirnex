import Foundation
import Testing

@testable import DirnexCore

/// Interlaced H.264 (PLAN.md §M42 ▸ Deinterlacing): which tracks may hold fields, and what each picture
/// says of its own: whether it is a field or a frame of macroblock pairs, and which field comes first.
@Suite("Picture fields in H.264")
struct H264PictureFieldTests {
    private static let mbaff = H264TestWriter.Sequence(
        frameMacroblocksOnly: false,
        macroblockAdaptiveFields: true
    )

    private func h264Reader(
        _ sequence: H264TestWriter.Sequence,
        bottomFieldOrderPresent: Bool = true,
        stated: Bool? = nil
    ) throws -> PictureFieldReader {
        let record = try #require(H264Configuration.record(
            sequence: H264TestWriter.sequence(sequence),
            picture: H264TestWriter.picture(bottomFieldOrderPresent: bottomFieldOrderPresent)
        ))
        return try #require(PictureFieldReader(.init(
            codec: MediaSampleFormat.code("avc1"),
            width: 320,
            height: 240,
            atoms: ["avcC": record],
            interlacing: .init(statedTopFieldFirst: stated)
        )))
    }

    private func packet(_ units: [Data]) -> Data {
        H264NALUnits.lengthPrefixed(units)
    }

    @Test("an H.264 frame of macroblock pairs shows its fields in the order of their counts")
    func h264Frames() throws {
        let sequence = Self.mbaff
        var reader = try h264Reader(sequence)
        func frame(_ deltaBottom: Int) -> Data {
            packet([H264TestWriter.slice(sequence, idr: true, type: 2, deltaBottom: deltaBottom)])
        }
        #expect(reader.scan(frame(1)) == .interlaced(topFieldFirst: true))
        #expect(reader.scan(frame(-1)) == .interlaced(topFieldFirst: false))
        #expect(
            reader.scan(frame(0)) == .interlaced(topFieldFirst: true),
            "counted alike: top first"
        )
        var stated = try h264Reader(sequence, stated: false)
        #expect(
            stated.scan(frame(0)) == .interlaced(topFieldFirst: false),
            "counted alike: as the file says"
        )
        #expect(
            stated.scan(frame(1)) == .interlaced(topFieldFirst: true),
            "the stream wins where it says"
        )
    }

    @Test(
        "an H.264 field picture says which field leads, and a frame coded whole beside it is progressive"
    )
    func h264Fields() throws {
        let sequence = H264TestWriter.Sequence(frameMacroblocksOnly: false)
        var reader = try h264Reader(sequence, bottomFieldOrderPresent: false)
        let fields = packet([
            H264TestWriter.slice(sequence, idr: true, type: 2, bottomField: true),
            H264TestWriter.slice(sequence, type: 2, bottomField: false)
        ])
        #expect(reader.scan(fields) == .interlaced(topFieldFirst: false))
        let topFirst = packet(
            [H264TestWriter.slice(sequence, type: 0, frameNumber: 1, bottomField: false)]
        )
        #expect(reader.scan(topFirst) == .interlaced(topFieldFirst: true))
        // x264's --fake-interlaced: a progressive film in a stream that may code fields.
        #expect(
            reader.scan(packet([H264TestWriter.slice(sequence, type: 0, frameNumber: 2)])) == .progressive
        )
    }

    @Test(
        "an H.264 picture's timing message says whether it is interlaced, read past the decoder's delays"
    )
    func h264PictureStructure() throws {
        var sequence = Self.mbaff
        sequence.pictureStructurePresent = true
        sequence.timingDelayLengths = [24, 9]
        sequence.reorderDepth = 2
        let parameters = try #require(H264SequenceParameters(H264TestWriter.sequence(sequence)))
        #expect(parameters.pictureStructurePresent)
        #expect(parameters.pictureTimingDelayBits == 33)
        #expect(parameters.macroblockAdaptiveFields)
        #expect(
            parameters.reorderDepth == 2,
            "the reorder depth is still read past the reference decoder"
        )
        var reader = try h264Reader(sequence)
        func frame(_ structure: Int, deltaBottom: Int = 0, unregistered: Int = 0) -> Data {
            packet([
                H264TestWriter.pictureTiming(
                    structure: structure,
                    delayLengths: [24, 9],
                    unregisteredFirst: unregistered
                ),
                H264TestWriter.slice(sequence, idr: true, type: 2, deltaBottom: deltaBottom)
            ])
        }
        #expect(
            reader.scan(frame(4)) == .interlaced(topFieldFirst: false),
            "counted alike: as the message says"
        )
        #expect(reader.scan(frame(3, unregistered: 30)) == .interlaced(topFieldFirst: true))
        #expect(reader.scan(frame(2)) == .interlaced(topFieldFirst: false))
        #expect(
            reader.scan(frame(4, deltaBottom: 1)) == .interlaced(topFieldFirst: true),
            "the counts win"
        )
        for structure in [0, 5, 6, 7, 8] {
            #expect(reader.scan(frame(structure)) == .progressive, "pic_struct \(structure)")
        }
    }

    @Test(
        "an H.264 timing message makes a frame coded whole interlaced, which without it is progressive"
    )
    func h264StructureOfWholeFrames() throws {
        var sequence = H264TestWriter.Sequence(frameMacroblocksOnly: false)
        sequence.pictureStructurePresent = true
        var reader = try h264Reader(sequence, bottomFieldOrderPresent: false)
        let slice = H264TestWriter.slice(sequence, idr: true, type: 2)
        #expect(reader.scan(packet([H264TestWriter.pictureTiming(structure: 4), slice]))
            == .interlaced(topFieldFirst: false))
        #expect(reader.scan(packet([slice])) == .progressive)
    }

    @Test("an H.264 track may be interlaced when its sequence may code fields, in Matroska and AVI")
    func h264Tracks() throws {
        func record(_ sequence: H264TestWriter.Sequence) throws -> Data {
            try #require(H264Configuration.record(
                sequence: H264TestWriter.sequence(sequence),
                picture: H264TestWriter.picture()
            ))
        }
        func matroska(_ record: Data, flag: UInt64 = 0) -> MediaSampleFormat.Interlacing? {
            var track = MatroskaTrack()
            track.number = 1
            track.kind = .video
            track.codecID = "V_MPEG4/ISO/AVC"
            track.codecPrivate = record
            track.video = .init(
                pixelWidth: 320,
                pixelHeight: 240,
                flagInterlaced: flag,
                fieldOrder: 1
            )
            guard case let .video(format)? = track.sampleFormat(firstFrame: nil) else { return nil }
            return format.interlacing
        }
        #expect(try matroska(record(Self.mbaff)) == .init(statedTopFieldFirst: true))
        #expect(try matroska(record(Self.mbaff), flag: 2) == nil)
        #expect(try matroska(record(.init())) == nil)

        var stream = AVIStream()
        stream.kind = .video
        stream.video = .init()
        stream.video?.compression = "H264"
        stream.video?.width = 320
        stream.video?.height = 240
        let units = [H264TestWriter.sequence(Self.mbaff), H264TestWriter.picture()]
        guard case let .video(avi)? = stream.sampleFormat(firstFrame: H264TestWriter.annexB(units)) else {
            Issue.record("no format for an AVI H.264 stream")
            return
        }
        #expect(avi.interlacing == .init())
        #expect(PictureFieldReader(avi) != nil)
    }
}
