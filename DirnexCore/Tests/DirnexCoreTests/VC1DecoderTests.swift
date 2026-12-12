import Foundation
import Testing

@testable import VC1Video

/// The VC-1 decoder against FFmpeg on minted streams (PLAN.md §M44 ▸ Slices 3 to 5). FFmpeg has no
/// VC-1 encoder, so `scripts/generate_vc1_fixtures.py` is one, and FFmpeg's decode of what it writes is
/// the reference. Its I-pictures reach what the WMV sample on this Mac does not: PQUANT 1 and from 8
/// up, every quantizer and coding set, the DC escape, every escape-mode size, the simple profile, and
/// sizes of no whole macroblocks. Its P-pictures (the `p-` streams) reach the half-sample bicubic
/// mode, every vector range, FASTUVMC, every transform type at frame, macroblock and block level, every
/// bitplane coding, the non-uniform quantizer's level 0, VSTRANSFORM off, and a picture one macroblock
/// wide, none of which the sample asks for. The rest take Slice 5's tools: overlap smoothing, DQUANT 1
/// and 2, range reduction and intensity compensation (docs/VC1-VIDEO.md ▸ Main-profile tools), and the
/// `b-` streams B- and BI-pictures (▸ B-pictures).
@Suite("VC-1 decoder, minted streams")
struct VC1DecoderTests {
    static let names = [
        "main-low-steps",
        "main-high-steps",
        "simple-odd",
        "main-explicit-odd",
        "main-nonuniform",
        "p-main-modes",
        "p-main-odd",
        "p-simple",
        "p-main-nonuniform",
        "p-main-narrow",
        "p-main-overlap",
        "p-simple-overlap",
        "p-main-dquant",
        "p-main-dquant-edges",
        "p-main-dquant2",
        "p-main-range",
        "p-main-intensity",
        "b-main-modes",
        "b-main-odd",
        "b-main-dquant",
        "b-main-bi",
        "b-main-narrow"
    ]

    @Test("each picture matches FFmpeg's, byte for byte", arguments: names)
    func fixture(name: String) throws {
        let stream = try VC1Fixtures.stream(name)
        let reference = try VC1Fixtures.reference(name, width: stream.width, height: stream.height)
        let decoder = try #require(stream.decoder())
        #expect(stream.frames.count >= 8 && reference.count == stream.frames.count)
        // The decoder gives the pictures in decode order, and FFmpeg in showing order, the frames' times.
        let pictures = try stream.frames.enumerated().map { index, frame in
            try #require(decoder.decode(frame), "picture \(index) decoded nothing")
        }
        let shown = stream.times.indices.sorted { (stream.times[$0], $0) < (stream.times[$1], $1) }
        for (place, (index, theirs)) in zip(shown, reference).enumerated() {
            let report = VC1Difference(pictures[index], theirs)
            #expect(report.isNone, "picture \(index), shown \(place): \(report)")
        }
        #expect(decoder.damagedPictures == 0)
    }

    /// The negative control: the comparison above sees one bit, in an I-picture and in a P-picture.
    @Test(
        "a flipped bit changes the picture",
        arguments: [("main-low-steps", 0), ("p-main-modes", 3)]
    )
    func flippedBit(name: String, index: Int) throws {
        let stream = try VC1Fixtures.stream(name)
        let reference = try VC1Fixtures.reference(name, width: stream.width, height: stream.height)
        let decoder = try #require(stream.decoder())
        for frame in stream.frames.prefix(index) {
            _ = decoder.decode(frame)
        }
        var frame = stream.frames[index]
        frame[frame.count / 2] ^= 0x10
        let picture = try #require(decoder.decode(frame))
        #expect(!VC1Difference(picture, reference[index]).isNone)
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

    @Test("a P-picture cut short is counted damaged, and the I-picture after it decodes whole")
    func predictedCutShort() throws {
        let stream = try VC1Fixtures.stream("p-simple")
        let reference = try VC1Fixtures.reference(
            "p-simple",
            width: stream.width,
            height: stream.height
        )
        let decoder = try #require(stream.decoder())
        for frame in stream.frames.prefix(3) {
            _ = decoder.decode(frame)
        }
        #expect(decoder.decode(Array(stream.frames[3].prefix(stream.frames[3].count / 2))) != nil)
        #expect(decoder.damagedPictures == 1)
        // Frame 4 is an I-picture, and the P-picture after it predicts from it with RND set anew.
        for index in 4..<6 {
            let picture = try #require(decoder.decode(stream.frames[index]))
            #expect(VC1Difference(picture, reference[index]).isNone, "picture \(index)")
        }
        #expect(decoder.damagedPictures == 1)
    }

    @Test("an I-picture cut short under overlap smoothing keeps the frame's samples past the break")
    func overlapCutShort() throws {
        let stream = try VC1Fixtures.stream("p-main-overlap")
        let reference = try VC1Fixtures.reference(
            "p-main-overlap",
            width: stream.width,
            height: stream.height
        )
        let decoder = try #require(stream.decoder())
        // Frames 7 and 0 are I-pictures at PQUANT 9 and 11, both smoothed. Frame 7 goes into one frame
        // and leaves its samples in the smoothing planes; frame 0, cut to its first few macroblocks,
        // goes into the other, which still holds the 128 it was allocated with. Its rows past the
        // break keep that, where the smoothing planes would give frame 7's.
        #expect(VC1Difference(try #require(decoder.decode(stream.frames[7])), reference[7]).isNone)
        let picture = try #require(decoder.decode(Array(stream.frames[0].prefix(40))))
        #expect(decoder.damagedPictures == 1)
        #expect(picture.luma.suffix(64 * 16).allSatisfy { $0 == 128 })
        let next = try #require(decoder.decode(stream.frames[7]))
        #expect(VC1Difference(next, reference[7]).isNone)
        #expect(decoder.damagedPictures == 1)
    }

    @Test("a P-picture with no picture before it gives nothing")
    func predictedFirst() throws {
        let stream = try VC1Fixtures.stream("p-main-modes")
        let decoder = try #require(stream.decoder())
        #expect(decoder.decode(stream.frames[1]) == nil)
        #expect(decoder.damagedPictures == 0)
    }

    @Test(
        "bytes at random never read past a buffer, whatever they decode to",
        arguments: [
            "simple-odd",
            "p-main-overlap",
            "p-main-dquant",
            "p-main-dquant2",
            "p-main-range",
            "b-main-modes",
            "b-main-bi"
        ]
    )
    func noise(name: String) throws {
        let stream = try VC1Fixtures.stream(name)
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

/// An RCV file (ST 421 Annex L): the sequence's STRUCT_C and size, then each frame's bytes and time.
struct VC1RCVStream {
    let configuration: [UInt8]
    let width: Int
    let height: Int
    let frames: [[UInt8]]
    /// Each frame's time in milliseconds, when it is shown.
    let times: [Int]

    init(_ bytes: [UInt8]) throws {
        func word(_ offset: Int) -> Int {
            Int(bytes[offset]) | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]) << 16
                | Int(bytes[offset + 3]) << 24
        }
        try #require(bytes.count >= 36 && bytes[3] == 0xC5 && word(4) == 4 && word(20) == 0xC)
        configuration = Array(bytes[8..<12])
        height = word(12)
        width = word(16)
        var frames: [[UInt8]] = [], times: [Int] = []
        var offset = 36
        while offset + 8 <= bytes.count {
            let size = word(offset) & 0xFF_FFFF
            try #require(offset + 8 + size <= bytes.count)
            frames.append(Array(bytes[offset + 8..<offset + 8 + size]))
            times.append(word(offset + 4))
            offset += 8 + size
        }
        try #require(frames.count == word(0) & 0xFF_FFFF)
        self.frames = frames
        self.times = times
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
