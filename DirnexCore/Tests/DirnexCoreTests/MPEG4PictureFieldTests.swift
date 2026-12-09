import Foundation
import MPEG4Video
import Testing

@testable import DirnexCore

/// Interlaced MPEG-4 Part 2 (PLAN.md §M43 ▸ Slice 5): which tracks may hold fields, and the order each
/// plane states, read from Lavc's interlaced fixtures (`scripts/generate_mpeg4_fixtures.py`).
@Suite("Picture fields in MPEG-4")
struct MPEG4PictureFieldTests {
    typealias Fixtures = MPEG4DecoderTests

    /// The fixture's format as a container gives it, said to be maybe interlaced as Matroska and AVI
    /// say it of an interlaced layer.
    private func reader(_ name: String, stated: Bool? = nil) throws -> PictureFieldReader? {
        var format = try MPEG4VisualDecoderTests.format(name)
        format.interlacing = .init(statedTopFieldFirst: stated)
        return PictureFieldReader(format)
    }

    /// FFmpeg marks every picture of these interlaced, top field first or not as given: measured
    /// 2026-12-09 with `ffprobe -show_frames`.
    @Test(
        "every picture of an interlaced layer is interlaced, in the order its plane states",
        arguments: [
            ("lavc-interlaced", true), ("lavc-interlaced-bff-alternate", false),
            ("lavc-interlaced-bframes", true), ("lavc-interlaced-qpel-bframes", false),
            ("lavc-field-greys-top", true), ("lavc-field-greys-bottom", false)
        ]
    )
    func planes(name: String, topFieldFirst: Bool) throws {
        var reader = try #require(try reader(name))
        let scans = try Fixtures.stream(name).packets.map { reader.scan(Data($0)) }
        #expect(scans.allSatisfy { $0 == .interlaced(topFieldFirst: topFieldFirst) }, "\(scans)")
    }

    @Test(
        "a plane that repeats the picture before keeps the order of the last, and the file's first"
    )
    func notCoded() throws {
        let name = "lavc-interlaced-bff-alternate"
        let layer = try #require(MPEG4Layer(configuration: Fixtures.stream(name).configuration))
        // A P-plane's header with `vop_coded` 0, at time 0.
        var bits = GolombBitWriter()
        bits.write(1, bits: 2)
        bits.write(0b01, bits: 2)
        bits.write(0, bits: layer.timeIncrementBits)
        bits.write(0b10, bits: 2)
        bits.write(0x7F, bits: 7)
        let repeated = Data([0, 0, 1, 0xB6] + bits.bytes)
        #expect(layer.topFieldFirst([UInt8](repeated)) == nil)

        var stated = try #require(try reader(name, stated: false))
        #expect(stated.scan(repeated) == .interlaced(topFieldFirst: false), "the file's order")
        var unstated = try #require(try reader(name))
        #expect(unstated.scan(repeated) == .interlaced(topFieldFirst: true), "top first, else")
        let first = try Fixtures.stream(name).packets[0]
        #expect(unstated.scan(Data(first)) == .interlaced(topFieldFirst: false))
        #expect(unstated.scan(repeated) == .interlaced(topFieldFirst: false), "the last plane's")
    }

    @Test("a progressive layer has no fields to read, whatever the file says")
    func progressive() throws {
        #expect(try reader("lavc-bframes-matrices") == nil)
        let configuration = try Fixtures.stream("lavc-bframes-matrices").configuration
        #expect(MPEG4Layer(configuration: configuration)?.topFieldFirst(configuration) == nil)
    }

    @Test("Matroska and AVI say an interlaced layer may hold fields, and a progressive one not")
    func containers() throws {
        func matroska(_ name: String, flag: UInt64 = 0) throws -> MediaSampleFormat.Interlacing?? {
            var track = MatroskaTrack()
            track.number = 1
            track.kind = .video
            track.codecID = "V_MPEG4/ISO/ASP"
            track.codecPrivate = Data(try Fixtures.stream(name).configuration)
            track.video = .init(pixelWidth: 96, pixelHeight: 64, flagInterlaced: flag, fieldOrder: 6)
            guard case let .video(format)? = track.sampleFormat(firstFrame: nil) else { return nil }
            return .some(format.interlacing)
        }
        #expect(try matroska("lavc-interlaced") == .some(.init(statedTopFieldFirst: false)))
        #expect(try matroska("lavc-interlaced", flag: 2) == .some(nil))
        #expect(try matroska("lavc-bframes-matrices") == .some(nil))

        func avi(_ name: String) throws -> MediaSampleFormat.Video? {
            var stream = AVIStream()
            stream.kind = .video
            stream.video = .init()
            stream.video?.compression = "XVID"
            stream.video?.width = 96
            stream.video?.height = 64
            let first = Data(try Fixtures.stream(name).packets[0])
            guard case let .video(format)? = stream.sampleFormat(firstFrame: first) else { return nil }
            return format
        }
        let interlaced = try #require(try avi("lavc-interlaced"))
        #expect(interlaced.interlacing == .init())
        #expect(PictureFieldReader(interlaced) != nil)
        #expect(try avi("lavc-bframes-matrices")?.interlacing == nil)
    }
}
