import Foundation
import Testing

@testable import VC1Video

/// The VC-1 decoder against FFmpeg on minted streams (PLAN.md §M44 ▸ Slice 3). FFmpeg has no VC-1
/// encoder, so `scripts/generate_vc1_fixtures.py` is one: it writes I-pictures that reach what the WMV
/// sample on this Mac does not (PQUANT 1 and from 8 up, every quantizer and coding set, the DC escape,
/// every escape-mode size, the simple profile, sizes of no whole macroblocks), and FFmpeg's decode of
/// them is the reference.
@Suite("VC-1 decoder, minted streams")
struct VC1DecoderTests {
    static let names = [
        "main-low-steps",
        "main-high-steps",
        "simple-odd",
        "main-explicit-odd",
        "main-nonuniform"
    ]

    @Test("each picture matches FFmpeg's, byte for byte", arguments: names)
    func fixture(name: String) throws {
        let stream = try VC1Fixtures.stream(name)
        let reference = try VC1Fixtures.reference(name, width: stream.width, height: stream.height)
        let decoder = try #require(stream.decoder())
        #expect(stream.frames.count == 8 && reference.count == 8)
        for (index, (frame, theirs)) in zip(stream.frames, reference).enumerated() {
            let picture = try #require(decoder.decode(frame), "picture \(index) decoded nothing")
            let report = VC1Difference(picture, theirs)
            #expect(report.isNone, "picture \(index): \(report)")
        }
        #expect(decoder.damagedPictures == 0)
    }

    /// The negative control: the comparison above sees one bit.
    @Test("a flipped bit changes the picture")
    func flippedBit() throws {
        let stream = try VC1Fixtures.stream("main-low-steps")
        let reference = try VC1Fixtures.reference(
            "main-low-steps",
            width: stream.width,
            height: stream.height
        )
        var frame = stream.frames[0]
        frame[frame.count / 2] ^= 0x10
        let decoder = try #require(stream.decoder())
        let picture = try #require(decoder.decode(frame))
        #expect(!VC1Difference(picture, reference[0]).isNone)
    }

    @Test("a picture cut short is counted damaged, and the next one decodes whole")
    func cutShort() throws {
        let stream = try VC1Fixtures.stream("main-nonuniform")
        let reference = try VC1Fixtures.reference(
            "main-nonuniform",
            width: stream.width,
            height: stream.height
        )
        let decoder = try #require(stream.decoder())
        #expect(decoder.decode(Array(stream.frames[0].prefix(stream.frames[0].count / 2))) != nil)
        #expect(decoder.damagedPictures == 1)
        let picture = try #require(decoder.decode(stream.frames[1]))
        #expect(VC1Difference(picture, reference[1]).isNone)
        #expect(decoder.damagedPictures == 1)
    }

    @Test("a skipped picture repeats the last one, and before any gives nothing")
    func skipped() throws {
        let stream = try VC1Fixtures.stream("main-explicit-odd")
        let decoder = try #require(stream.decoder())
        #expect(decoder.decode([]) == nil)
        let picture = try #require(decoder.decode(stream.frames[0]))
        #expect(decoder.decode([]) == picture)
        #expect(decoder.decode([0]) == picture)
        decoder.reset()
        #expect(decoder.decode([]) == nil)
    }

    @Test("a P-picture gives nothing yet")
    func predicted() throws {
        let stream = try VC1Fixtures.stream("main-high-steps")
        let decoder = try #require(stream.decoder())
        _ = decoder.decode(stream.frames[0])
        // FRMCNT 00, then PTYPE 1: a P-picture in a sequence without interpolation or B-pictures.
        #expect(decoder.decode([0b0010_0000, 0xFF, 0xFF]) == nil)
    }

    @Test("bytes at random never read past a buffer, whatever they decode to")
    func noise() throws {
        let stream = try VC1Fixtures.stream("simple-odd")
        let decoder = try #require(stream.decoder())
        var generator = SeededGenerator(seed: 0x5643_3121)
        var pictures = 0
        for length in 2..<200 {
            let packet = (0..<length).map { _ in UInt8(truncatingIfNeeded: generator.next()) }
            if decoder.decode(packet) != nil { pictures += 1 }
        }
        #expect(pictures > 0 && decoder.damagedPictures > 0)
    }
}

/// An RCV file (ST 421 Annex L): the sequence's STRUCT_C and size, then each frame's bytes.
struct VC1RCVStream {
    let configuration: [UInt8]
    let width: Int
    let height: Int
    let frames: [[UInt8]]

    init(_ bytes: [UInt8]) throws {
        func word(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
        }
        try #require(bytes.count >= 36 && bytes[3] == 0xC5 && word(4) == 4 && word(20) == 0xC)
        configuration = Array(bytes[8..<12])
        height = word(12)
        width = word(16)
        var frames: [[UInt8]] = []
        var offset = 36
        while offset + 8 <= bytes.count {
            let size = word(offset) & 0xFF_FFFF
            try #require(offset + 8 + size <= bytes.count)
            frames.append(Array(bytes[offset + 8..<offset + 8 + size]))
            offset += 8 + size
        }
        try #require(frames.count == word(0) & 0xFF_FFFF)
        self.frames = frames
    }

    func decoder() -> VC1Decoder? {
        VC1Decoder(width: width, height: height, configuration: configuration)
    }
}

enum VC1Fixtures {
    static func stream(_ name: String) throws -> VC1RCVStream {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "rcv", subdirectory: "Fixtures/VC1")
        )
        return try VC1RCVStream([UInt8](Data(contentsOf: url)))
    }

    /// FFmpeg's pictures, in order, for a stream of `width` × `height`.
    static func reference(_ name: String, width: Int, height: Int) throws -> [VC1Picture] {
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: "yuv.deflate",
                subdirectory: "Fixtures/VC1"
            )
        )
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        let lumaSize = width * height, chromaSize = chromaWidth * chromaHeight
        let size = lumaSize + 2 * chromaSize
        try #require(raw.count % size == 0)
        let bytes = [UInt8](raw)
        return stride(from: 0, to: bytes.count, by: size).map { start in
            VC1Picture(
                width: width,
                height: height,
                luma: Array(bytes[start..<start + lumaSize]),
                cb: Array(bytes[start + lumaSize..<start + lumaSize + chromaSize]),
                cr: Array(bytes[start + lumaSize + chromaSize..<start + size])
            )
        }
    }
}
