import Foundation
import Testing

@testable import DirnexCore

/// MPEG-1, MPEG-2 and MPEG-4 Part 2 tracks in Matroska, and the pixel shape and colours every picture
/// is shown with. VideoToolbox decodes all three but reads neither the shape nor, for standard
/// definition, the colours from their headers (`MediaSampleFormat.PixelAspectRatio`, `VideoColour`).
@Suite("MPEG video formats")
struct MPEGVideoFormatTests {
    /// A sequence header for `width` × `height`, 4:3 at 25 frames, a sequence extension (Main profile,
    /// interlaced unless `progressive`), and, when `colour` is given, a sequence display extension stating it: the headers
    /// mkvmerge puts in an MPEG-2 track's private data and at the start of every key frame.
    static func mpeg2Headers(
        width: Int = 720,
        height: Int = 576,
        colour: [Int]? = [5, 5, 5],
        progressive: Bool = false
    ) -> Data {
        var header = GolombBitWriter()
        header.write(width, bits: 12)
        header.write(height, bits: 12)
        header.write(2, bits: 4)
        header.write(3, bits: 4)
        header.write(0x3FFFF, bits: 18)
        header.write(1, bits: 1)
        header.write(112, bits: 10)
        header.write(0, bits: 3)
        var sequence = GolombBitWriter()
        sequence.write(1, bits: 4)
        sequence.write(0x48, bits: 8)
        sequence.write(progressive ? 1 : 0, bits: 1)
        sequence.write(1, bits: 2)
        sequence.write(0, bits: 16)
        sequence.write(1, bits: 1)
        sequence.write(0, bits: 16)
        var data = Data([0, 0, 1, 0xB3] + header.bytes + [0, 0, 1, 0xB5] + sequence.bytes)
        if let colour {
            var display = GolombBitWriter()
            display.write(2, bits: 4)
            display.write(1, bits: 3)
            display.write(1, bits: 1)
            for code in colour {
                display.write(code, bits: 8)
            }
            display.write(width, bits: 14)
            display.write(1, bits: 1)
            display.write(height, bits: 14)
            data.append(contentsOf: [0, 0, 1, 0xB5] + display.bytes)
        }
        return data
    }

    /// A picture header's start, enough to end the headers before it.
    static let picture = Data([0, 0, 1, 0x00, 0x00, 0x0F, 0xFF, 0xF8])

    private func track(
        _ codec: String,
        width: UInt64 = 720,
        height: UInt64 = 576,
        _ configure: (inout MatroskaTrack) -> Void = { _ in }
    ) -> MatroskaTrack {
        var track = MatroskaTrack()
        track.number = 1
        track.kind = .video
        track.codecID = codec
        track.video = .init(pixelWidth: width, pixelHeight: height)
        configure(&track)
        return track
    }

    private func video(_ track: MatroskaTrack, firstFrame: Data? = nil) throws -> MediaSampleFormat.Video {
        guard case let .video(video)? = track.sampleFormat(firstFrame: firstFrame) else {
            Issue.record("no video format for \(track.codecID)")
            throw CancellationError()
        }
        return video
    }

    /// Primaries, transfer and matrix, in that order.
    private func colour(_ codes: [Int?]) -> MediaSampleFormat.VideoColour {
        .init(primaries: codes[0], transfer: codes[1], matrix: codes[2])
    }

    @Test("a PAL MPEG-2 track is mp2v with no configuration, shown 16:15, in the colours it states")
    func mpeg2() throws {
        let format = try video(track("V_MPEG2") {
            $0.codecPrivate = Self.mpeg2Headers()
            $0.video?.displayWidth = 768
            $0.video?.displayHeight = 576
        })
        #expect(MediaCodecName.fourCharacterText(format.codec) == "mp2v")
        #expect(format.atoms.isEmpty, "VideoToolbox reads the headers in the frames")
        #expect(format.width == 720 && format.height == 576)
        #expect(format.pixelAspectRatio == .init(horizontal: 16, vertical: 15))
        // BT.470BG three times: EBU 3213's primaries, and BT.601's curve and matrix, as Core Video
        // names them.
        #expect(format.colour == colour([5, 6, 6]))
    }

    @Test("MPEG-2's colours come from the first key frame only when the private data has no headers")
    func mpeg2FirstFrame() throws {
        let headless = track("V_MPEG2")
        #expect(headless.formatReadsFirstFrame)
        let frame = Self.mpeg2Headers(colour: [1, 1, 1]) + Self.picture
        #expect(try video(headless, firstFrame: frame).colour == colour([1, 1, 1]))
        let withHeaders = track("V_MPEG2") { $0.codecPrivate = Self.mpeg2Headers() }
        #expect(!withHeaders.formatReadsFirstFrame)
        #expect(try video(withHeaders, firstFrame: frame).colour == colour([5, 6, 6]))
        // A display extension after the first picture belongs to no sequence the track starts with.
        let late = Self.mpeg2Headers(colour: nil) + Self.picture + Self.mpeg2Headers(
            colour: [1, 1, 1]
        )
        #expect(MPEGVideoSequence.statedColour(late) == nil)
    }

    @Test(
        "with no colours stated, standard definition is taken by its lines and HD left to the decoder"
    )
    func guessedColour() throws {
        let pal = try video(track("V_MPEG2") { $0.codecPrivate = Self.mpeg2Headers(colour: nil) })
        #expect(pal.colour == colour([5, 6, 6]))
        let ntsc = try video(track("V_MPEG2", height: 480) {
            $0.codecPrivate = Self.mpeg2Headers(height: 480, colour: nil)
        })
        #expect(ntsc.colour == colour([6, 6, 6]))
        let hd = try video(track("V_MPEG2", width: 1920, height: 1080) {
            $0.codecPrivate = Self.mpeg2Headers(width: 1920, height: 1080, colour: nil)
        })
        #expect(hd.colour == nil)
        // "Unspecified" (2) states nothing, so each code is guessed in its place.
        let unspecified = try video(track("V_MPEG2") {
            $0.codecPrivate = Self.mpeg2Headers(colour: [2, 2, 1])
        })
        #expect(unspecified.colour == colour([5, 6, 1]))
        let mpeg1 = try video(track("V_MPEG1", width: 352, height: 288))
        #expect(MediaCodecName.fourCharacterText(mpeg1.codec) == "mp1v")
        #expect(mpeg1.colour == colour([5, 6, 6]))
        #expect(!track("V_MPEG1").formatReadsFirstFrame, "MPEG-1 states no colours")
    }

    @Test("stated codes become the ones Core Video names, and those it names stay")
    func namedCodes() {
        let named = MediaSampleFormat.VideoColour(statedPrimaries: 6, transfer: 7, matrix: 1)
        #expect(named == colour([6, 7, 1]))
        let renamed = MediaSampleFormat.VideoColour(statedPrimaries: 7, transfer: 4, matrix: 4)
        #expect(renamed == colour([6, 6, 6]))
        let unnamed = MediaSampleFormat.VideoColour(statedPrimaries: 4, transfer: 2, matrix: 0)
        #expect(unnamed == colour([nil, nil, nil]))
    }

    @Test(
        "the display size gives the pixel shape: in pixels, as a ratio, and none when square or unknown"
    )
    func pixelShape() {
        typealias Shape = MediaSampleFormat.PixelAspectRatio
        func shape(_ width: UInt64, _ height: UInt64, _ shown: (UInt64?, UInt64?), unit: UInt64 = 0) -> Shape? {
            MatroskaTrack.Video(
                pixelWidth: width,
                pixelHeight: height,
                displayWidth: shown.0,
                displayHeight: shown.1,
                displayUnit: unit
            ).pixelAspectRatio
        }
        #expect(shape(720, 576, (768, 576)) == Shape(horizontal: 16, vertical: 15))
        #expect(shape(720, 480, (854, 480)) == Shape(horizontal: 427, vertical: 360))
        #expect(
            shape(352, 288, (4, 3), unit: 3) == Shape(horizontal: 12, vertical: 11),
            "Lavf's MPEG-1"
        )
        #expect(
            shape(720, 576, (1024, nil)) == Shape(horizontal: 64, vertical: 45),
            "height by default"
        )
        #expect(shape(1440, 1080, (16, 9), unit: 3) == Shape(horizontal: 4, vertical: 3))
        #expect(shape(1920, 1080, (nil, nil)) == nil)
        #expect(shape(1920, 1080, (1920, 1080)) == nil)
        #expect(shape(720, 576, (nil, nil), unit: 3) == nil, "a ratio has no default")
        #expect(shape(720, 576, (768, 576), unit: 4) == nil, "the unknown unit")
        #expect(shape(720, 576, (0, 576)) == nil)
        #expect(shape(0, 0, (768, 576)) == nil)
        #expect(shape(720, 576, (.max, 576)) == nil, "too large to multiply")
    }

    @Test("every codec takes the pixel shape from the container")
    func everyCodecTakesTheShape() throws {
        let h264 = try video(track("V_MPEG4/ISO/AVC") {
            $0.codecPrivate = Data([1, 2, 3])
            $0.video?.displayWidth = 1024
        })
        #expect(h264.pixelAspectRatio == .init(horizontal: 64, vertical: 45))
        #expect(h264.colour == nil, "H.264 states its own colours")
        #expect(try video(track("V_VP8")).pixelAspectRatio == nil)
    }

    @Test("MPEG-4 Part 2 takes its headers from the private data whole, or from the first key frame")
    func mpeg4() throws {
        let headers = MPEG4VisualTests.xvidHeaders
        let format = try video(
            track("V_MPEG4/ISO/ASP", width: 640, height: 480) { $0.codecPrivate = headers }
        )
        #expect(MediaCodecName.fourCharacterText(format.codec) == "mp4v")
        #expect(format.atoms == ["esds": MPEG4Visual.esds(configuration: headers)])
        #expect(format.colour == colour([6, 6, 6]), "Xvid states no colours")
        let headless = track("V_MPEG4/ISO/SP")
        #expect(headless.formatReadsFirstFrame)
        #expect(!track("V_MPEG4/ISO/AP") { $0.codecPrivate = headers }.formatReadsFirstFrame)
        let fromFrame = try video(headless, firstFrame: headers + MPEG4VisualTests.plane(0))
        #expect(fromFrame.atoms == ["esds": MPEG4Visual.esds(configuration: headers)])
        #expect(
            headless.sampleFormat(firstFrame: MPEG4VisualTests.plane(1)) == nil,
            "no layer, no format"
        )
        #expect(MPEG4Visual.layerConfiguration(Data([0, 0, 1, 0xB0, 3])) == nil)
    }

    @Test("an MPEG-4 visual object's signal type states its colours")
    func mpeg4Colour() {
        // No identifier, a video object, a signal type: video format 5, full range off, then colour
        // codes 1, 1, 1.
        var object = GolombBitWriter()
        object.write(0, bits: 1)
        object.write(1, bits: 4)
        object.write(1, bits: 1)
        object.write(5, bits: 3)
        object.write(0, bits: 1)
        object.write(1, bits: 1)
        for code in [1, 1, 1] {
            object.write(code, bits: 8)
        }
        let stated = Data([0, 0, 1, 0xB0, 3, 0, 0, 1, 0xB5] + object.bytes)
            + Data([0, 0, 1, 0, 0, 0, 1, 0x20, 0, 0x84])
        #expect(MPEG4Visual.statedColour(configuration: stated) == colour([1, 1, 1]))
        #expect(MPEG4Visual.statedColour(configuration: MPEG4VisualTests.xvidHeaders) == nil)
    }
}
