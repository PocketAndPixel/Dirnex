import DirnexCore
import Foundation
import Testing

@testable import VC1Video

/// The MS-MPEG-4 v3 and WMV1 decoder against FFmpeg (PLAN.md §M45 ▸ Slices 1 to 3), on the streams
/// `scripts/generate_msmpeg4_fixtures.py` writes. The `ffmpeg-` streams are FFmpeg's own encoder's,
/// and reach the three escapes, the DC escape, run-level tables 0 to 2 and, in `ffmpeg-p-`,
/// P-pictures. The `minted-` streams are the script's encoder's, and reach what FFmpeg's encoder never
/// writes: AC prediction from the left and from above, up to five slices, DC table 0, every pair of
/// tables, quantisers 1 to 31, and every way a key picture can end. In P-pictures, `minted-motion`
/// and `minted-motion-odd` add vector table 0, vector escapes and wraps, vectors reaching past the
/// edge, no skip bit, intra macroblocks with AC prediction, bands below the first and both roundings.
/// The `wmv1-` streams are the same two kinds for WMV1: FFmpeg's at bit rates that turn each
/// macroblock's own table and inter-intra prediction on and off, and the minted ones reaching those
/// tables, all four inter-intra directions, every length of the `00` escape, AC prediction and bands.
/// FFmpeg's inverse transform is not the decoder's, so the pictures are held to M43's bar
/// (`MPEG4DecoderTests.Distance`) rather than to every byte.
@Suite("MS-MPEG-4 decoder")
struct MSMPEG4DecoderTests {
    static let names = [
        "ffmpeg-176x144-q8",
        "ffmpeg-64x48-q2",
        "ffmpeg-50x38-q31",
        "ffmpeg-96x64-q1",
        "ffmpeg-p-112x80-q4",
        "ffmpeg-p-50x38-q9",
        "minted-slices",
        "minted-odd",
        "minted-motion",
        "minted-motion-odd",
        "wmv1-ffmpeg-176x144-q8",
        "wmv1-ffmpeg-50x38-q3",
        "wmv1-ffmpeg-p-112x80-q4",
        "wmv1-ffmpeg-p-50x38-q9",
        "wmv1-ffmpeg-p-96x64-q6",
        "wmv1-ffmpeg-p-320x240-q12",
        "wmv1-ffmpeg-p-112x80-q6",
        "wmv1-minted-slices",
        "wmv1-minted-motion",
        "wmv1-minted-motion-odd"
    ]

    @Test("each picture is within M43's bar of FFmpeg's", arguments: names)
    func fixture(name: String) throws {
        let stream = try MSMPEG4Stream(name)
        let reference = try stream.reference()
        let decoder = try #require(stream.decoder())
        #expect(stream.packets.count >= 3 && reference.count == stream.packets.count)
        for (index, (packet, theirs)) in zip(stream.packets, reference).enumerated() {
            let picture = try #require(decoder.decode(packet), "picture \(index) decoded nothing")
            let distance = MPEG4DecoderTests.Distance(picture, theirs)
            #expect(
                distance.decibels >= 50 && distance.largest <= 3,
                "picture \(index): \(distance.decibels) dB, \(distance.largest)"
            )
        }
        #expect(decoder.damagedPictures == 0)
    }

    /// ▸ The end of a key picture: the flip-flop after each of `minted-slices`' pictures, whose ends are
    /// on, off, on, no extension, on, an extension too long to read (with a flip-flop of 0), off, on, off.
    @Test("the flip-flop follows each key picture's end")
    func flipFlop() throws {
        let stream = try MSMPEG4Stream("minted-slices")
        let decoder = try #require(MSMPEG4Decoder(width: stream.width, height: stream.height))
        let flips = stream.packets.map { packet in
            _ = decoder.decode(packet)
            return decoder.flipFlop
        }
        #expect(flips == [true, false, true, false, true, true, false, true, false])
        decoder.reset()
        #expect(!decoder.flipFlop)
    }

    /// ▸ P-pictures ▸ Prediction ▸ Rounding, after each of `minted-motion`'s pictures: a key picture
    /// ending with the flip-flop on, four P-pictures taking turns, one ending with it off and two
    /// P-pictures that both round, one with no extension and one P-picture, then one with it on, one too
    /// long to read, which leaves it on, and three P-pictures taking turns again.
    @Test("P-pictures take turns at rounding while the flip-flop is on")
    func rounding() throws {
        let stream = try MSMPEG4Stream("minted-motion")
        let decoder = try #require(MSMPEG4Decoder(width: stream.width, height: stream.height))
        let turns = stream.packets.map { packet in
            _ = decoder.decode(packet)
            return decoder.withoutRounding
        }
        let expected = [
            true, false, true, false, true,
            true, false, false,
            true, false,
            true, true, false, true, false
        ]
        #expect(turns == expected)
    }

    @Test("a P-picture with no key picture before it gives nil, after a reset too")
    func predictedFirst() throws {
        let stream = try MSMPEG4Stream("ffmpeg-p-112x80-q4")
        let decoder = try #require(MSMPEG4Decoder(width: stream.width, height: stream.height))
        #expect(decoder.decode(stream.packets[1]) == nil)
        #expect(decoder.decode(stream.packets[0]) != nil)
        #expect(decoder.decode(stream.packets[1]) != nil)
        decoder.reset()
        #expect(decoder.decode(stream.packets[2]) == nil)
        #expect(decoder.damagedPictures == 0)
    }

    /// ▸ WMV1 ▸ Its header: the flip-flop each of `wmv1-minted-slices`' key pictures carries in its
    /// header, on and off in turn.
    @Test("a WMV1 key picture's header sets the flip-flop")
    func wmv1FlipFlop() throws {
        let stream = try MSMPEG4Stream("wmv1-minted-slices")
        let decoder = try #require(stream.decoder())
        let flips = stream.packets.map { packet in
            _ = decoder.decode(packet)
            return decoder.flipFlop
        }
        #expect(flips == [true, false, true, false, true, false, true, false])
    }

    /// The negative control for the version: each stream read as the other codec misses the bar, in
    /// its first picture for the minted streams and somewhere in FFmpeg's.
    @Test(
        "a stream read as the other version misses the bar",
        arguments: [
            "ffmpeg-p-112x80-q4",
            "minted-motion",
            "wmv1-ffmpeg-p-112x80-q4",
            "wmv1-minted-motion"
        ]
    )
    func otherVersion(name: String) throws {
        let stream = try MSMPEG4Stream(name)
        let reference = try stream.reference()
        let other: MSMPEG4Version = stream.version == .v3 ? .wmv1 : .v3
        let decoder = try #require(
            MSMPEG4Decoder(width: stream.width, height: stream.height, version: other)
        )
        let missed = zip(stream.packets, reference).contains { packet, theirs in
            guard let picture = decoder.decode(packet) else { return true }
            let distance = MPEG4DecoderTests.Distance(picture, theirs)
            return distance.decibels < 50 || distance.largest > 3
        }
        #expect(missed)
    }

    /// The negative control: the comparison above sees one bit, in a key picture or in a P-picture
    /// after one decoded whole.
    @Test(
        "a flipped bit takes the picture past the bar",
        arguments: zip(
            [
                "ffmpeg-176x144-q8", "minted-slices", "ffmpeg-p-112x80-q4", "minted-motion",
                "wmv1-ffmpeg-176x144-q8", "wmv1-minted-slices", "wmv1-ffmpeg-p-112x80-q4",
                "wmv1-minted-motion"
            ],
            [0, 0, 1, 1, 0, 0, 1, 1]
        )
    )
    func flippedBit(name: String, index: Int) throws {
        let stream = try MSMPEG4Stream(name)
        let reference = try stream.reference()
        let decoder = try #require(stream.decoder())
        for packet in stream.packets[..<index] {
            _ = decoder.decode(packet)
        }
        var packet = stream.packets[index]
        packet[packet.count / 3] ^= 0x10
        let picture = try #require(decoder.decode(packet))
        let distance = MPEG4DecoderTests.Distance(picture, reference[index])
        #expect(distance.decibels < 50 || distance.largest > 3)
    }

    @Test("a picture cut short is counted damaged, and the next one decodes whole")
    func cutShort() throws {
        let stream = try MSMPEG4Stream("ffmpeg-176x144-q8")
        let reference = try stream.reference()
        let decoder = try #require(MSMPEG4Decoder(width: stream.width, height: stream.height))
        let cut = Array(stream.packets[0].prefix(stream.packets[0].count / 2))
        let damaged = try #require(decoder.decode(cut))
        #expect(decoder.damagedPictures == 1)
        let before = MPEG4DecoderTests.Distance(damaged, reference[0])
        #expect(before.decibels < 50)
        let next = try #require(decoder.decode(stream.packets[1]))
        let distance = MPEG4DecoderTests.Distance(next, reference[1])
        #expect(distance.decibels >= 50 && distance.largest <= 3)
        #expect(decoder.damagedPictures == 1)
    }

    /// ▸ Pictures and ▸ The picture header: what gives no picture, each followed by zeros to 64 bytes.
    /// The P-picture has no key picture before it.
    static let refusals: [[UInt8]] = [
        // Kind 2.
        [0x80],
        // A key picture of quantiser 0.
        [0x00],
        // A key picture of quantiser 8 and slice code 22.
        [0x11, 0x60],
        // A P-picture of quantiser 8.
        [0x50]
    ]

    @Test("a packet too small gives nil")
    func tooSmall() throws {
        let decoder = try #require(MSMPEG4Decoder(width: 176, height: 144))
        #expect(decoder.decode([0]) == nil)
    }

    @Test("a refused header, or a P-picture first, gives nil", arguments: refusals)
    func refused(start: [UInt8]) throws {
        let packet = start + [UInt8](repeating: 0, count: 64 - start.count)
        let decoder = try #require(MSMPEG4Decoder(width: 176, height: 144))
        #expect(decoder.decode(packet) == nil)
        #expect(decoder.damagedPictures == 0)
    }

    @Test("a size no file holds is refused")
    func sizes() {
        #expect(MSMPEG4Decoder(width: 0, height: 144) == nil)
        #expect(MSMPEG4Decoder(width: 176, height: 8193) == nil)
        #expect(MSMPEG4Decoder(width: 1, height: 1) != nil)
    }
}

/// A fixture's AVI: its picture size, its version by its tag, and its packets, through the core's AVI
/// reader.
struct MSMPEG4Stream {
    let name: String
    let width: Int
    let height: Int
    let version: MSMPEG4Version
    let packets: [[UInt8]]

    init(_ name: String) throws {
        self.name = name
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: "avi",
                subdirectory: "Fixtures/MSMPEG4"
            )
        )
        let file = try AVIFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.kind == .video })
        let video = try #require(stream.video)
        #expect(["MP43", "WMV1"].contains(video.compression))
        version = video.compression == "WMV1" ? .wmv1 : .v3
        width = video.width
        height = abs(video.height)
        packets = try file.index().entries(stream.number).map { [UInt8](try file.read($0)) }
    }

    /// A decoder of the stream's version and size.
    func decoder() -> MSMPEG4Decoder? {
        MSMPEG4Decoder(width: width, height: height, version: version)
    }

    /// FFmpeg's pictures, in order.
    func reference() throws -> [VC1Picture] {
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: "yuv.deflate",
                subdirectory: "Fixtures/MSMPEG4"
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
