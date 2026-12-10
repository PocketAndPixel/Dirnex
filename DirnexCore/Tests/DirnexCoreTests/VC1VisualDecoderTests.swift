import Foundation
import Testing

@testable import DirnexCore
@testable import VC1Video

/// The core's VC-1 decoder as the player meets it (PLAN.md §M44 ▸ Slice 4): an ASF track's format, its
/// packets, and pictures written into the two-plane buffers Core Video hands out. What the pictures
/// hold is `VC1DecoderTests`'s business; this checks they arrive whole and where they belong.
@Suite("VC-1 decoder for the player")
struct VC1VisualDecoderTests {
    /// The format an ASF file gives a WMV3 stream like the fixture `name`.
    static func format(_ stream: VC1RCVStream) -> MediaSampleFormat.Video {
        .init(
            codec: MediaSampleFormat.code("WMV3"),
            width: stream.width,
            height: stream.height,
            atoms: ["WMV3": Data(stream.configuration)]
        )
    }

    static func packet(_ data: [UInt8], index: Int) -> MediaPacket {
        MediaPacket(
            track: 1,
            time: Int64(index) * 40_000_000,
            duration: 40_000_000,
            data: Data(data),
            isKeyframe: index == 0,
            frameCount: nil,
            isPreroll: false
        )
    }

    @Test("it takes WMV3 with a sequence header the core reads, and nothing else")
    func whatItDecodes() throws {
        let format = Self.format(try VC1Fixtures.stream("p-main-modes"))
        #expect(VC1VisualDecoder.decodes(format))
        #expect(VC1VisualDecoder(format) != nil)
        var other = format
        other.codec = MediaSampleFormat.code("WMV2")
        var bare = format
        bare.atoms = [:]
        var sizeless = format
        sizeless.width = 0
        var multiresolution = format
        var fields = VC1HeaderFields()
        fields.multiresolution = true
        multiresolution.atoms = ["WMV3": Data(fields.bytes)]
        // The core decodes B-pictures, and the player keeps the card until it puts them in order.
        let bidirectional = Self.format(try VC1Fixtures.stream("b-main-modes"))
        #expect(bidirectional.atoms["WMV3"].map {
            VC1Decoder.supports(
                width: bidirectional.width,
                height: bidirectional.height,
                configuration: [UInt8]($0)
            )
        } == true)
        for refused in [other, bare, sizeless, multiresolution, bidirectional] {
            #expect(!VC1VisualDecoder.decodes(refused))
            #expect(VC1VisualDecoder(refused) == nil)
        }
    }

    @Test("an ASF WMV3 stream's format: its size and its sequence header, which the core decodes")
    func sampleFormat() throws {
        let file = try ASFFile(
            source: SparseCaptureSource(fixture: "sample-1440p.wmv", folder: "ASF")
        )
        guard case let .video(format)? = file.streams[0].sampleFormat(firstFrame: nil) else {
            Issue.record("no picture format")
            return
        }
        #expect(
            format.codec == VC1VisualDecoder.codec && format.width == 2560 && format.height == 1440
        )
        #expect(
            format.atoms == [VC1VisualDecoder.sequenceAtom: Data([0x4D, 0xF9, 0x48, 0x01, 0x20])]
        )
        #expect(VC1VisualDecoder.decodes(format))
        #expect(
            VC1VisualDecoder(format)?.colour == .init(primaries: 1, transfer: 1, matrix: 1),
            "BT.709"
        )
        let plan = ASFPlaybackPlan(tracks: file.streams) { $0.sampleFormat(firstFrame: nil) != nil }
        #expect(plan.video?.number == 1)
    }

    @Test("each picture is written row by row, its chroma interleaved, leaving the rows' ends alone")
    func biplanar() throws {
        let stream = try VC1Fixtures.stream("p-main-odd")
        let reference = try VC1Fixtures.reference(
            "p-main-odd",
            width: stream.width,
            height: stream.height
        )
        let decoder = try #require(VC1VisualDecoder(Self.format(stream)))
        #expect(
            decoder.colour == .init(primaries: 6, transfer: 6, matrix: 6),
            "a small picture's guess"
        )
        let width = stream.width, height = stream.height
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        let lumaRowBytes = width + 7, chromaRowBytes = 2 * chromaWidth + 5
        for (index, frame) in stream.frames.enumerated() {
            let picture = try #require(decoder.decode(Self.packet(frame, index: index)))
            #expect(picture.width == width && picture.height == height)
            var luma = [UInt8](repeating: 0xAB, count: lumaRowBytes * height)
            var chroma = [UInt8](repeating: 0xAB, count: chromaRowBytes * chromaHeight)
            luma.withUnsafeMutableBytes { lumaBytes in
                chroma.withUnsafeMutableBytes { chromaBytes in
                    picture.write(
                        luma: lumaBytes.baseAddress!,
                        lumaRowBytes: lumaRowBytes,
                        chroma: chromaBytes.baseAddress!,
                        chromaRowBytes: chromaRowBytes
                    )
                }
            }
            let expected = reference[index]
            for row in 0..<height {
                let start = row * lumaRowBytes
                #expect(
                    Array(luma[start..<start + width]) == Array(
                        expected.luma[row * width..<(row + 1) * width]
                    )
                )
                #expect(luma[start + width..<start + lumaRowBytes].allSatisfy { $0 == 0xAB })
            }
            for row in 0..<chromaHeight {
                let start = row * chromaRowBytes
                let pairs = (0..<chromaWidth).flatMap { column in
                    [
                        expected.cb[row * chromaWidth + column],
                        expected.cr[row * chromaWidth + column]
                    ]
                }
                #expect(Array(chroma[start..<start + 2 * chromaWidth]) == pairs)
                #expect(
                    chroma[start + 2 * chromaWidth..<start + chromaRowBytes].allSatisfy { $0 == 0xAB }
                )
            }
        }
        #expect(decoder.damagedPictures == 0)
    }

    @Test("after a reset a P-picture gives nothing, and the next key picture decodes")
    func reset() throws {
        let stream = try VC1Fixtures.stream("p-simple")
        let decoder = try #require(VC1VisualDecoder(Self.format(stream)))
        #expect(decoder.decode(Self.packet(stream.frames[0], index: 0)) != nil)
        #expect(decoder.decode(Self.packet(stream.frames[1], index: 1)) != nil)
        decoder.reset()
        #expect(decoder.decode(Self.packet(stream.frames[2], index: 2)) == nil, "a P-picture")
        let key = try #require(
            decoder.decode(Self.packet(stream.frames[4], index: 4)),
            "an I-picture"
        )
        let reference = try VC1Fixtures.reference(
            "p-simple",
            width: stream.width,
            height: stream.height
        )
        #expect(
            key.luma == reference[4].luma && key.cb == reference[4].cb && key.cr == reference[4].cr
        )
    }
}
