import Foundation
import Testing

@testable import MPEG4Video

/// The MPEG-4 decoder over a stream rather than a picture (PLAN.md §M43 ▸ Slice 2): what it gives
/// for planes it does not decode, a layer that changes mid-stream, and damaged or cut packets.
@Suite("MPEG-4 decoder streams")
struct MPEG4DecoderStreamTests {
    typealias Fixtures = MPEG4DecoderTests

    /// Bits written most significant first, for headers made by hand.
    struct BitWriter {
        var bytes: [UInt8] = []
        var count = 0

        mutating func write(_ value: Int, _ width: Int) {
            for shift in stride(from: width - 1, through: 0, by: -1) {
                if count % 8 == 0 { bytes.append(0) }
                if (value >> shift) & 1 != 0 { bytes[bytes.count - 1] |= UInt8(0x80 >> (count % 8)) }
                count += 1
            }
        }

        /// `next_start_code()`: a zero, then ones to the byte.
        mutating func stuff() {
            write(0, 1)
            while count % 8 != 0 {
                write(1, 1)
            }
        }
    }

    /// A plane header of `kind` (`vop_coding_type`) up to `vop_coded`, and for a coded one its
    /// fields up to the f_codes, with no macroblocks.
    static func plane(kind: Int, coded: Bool, layer: MPEG4Layer) -> [UInt8] {
        var writer = BitWriter()
        writer.write(0x1B6, 32)
        writer.write(kind, 2)
        writer.write(0, 1)
        writer.write(1, 1)
        writer.write(1, layer.timeIncrementBits)
        writer.write(1, 1)
        writer.write(coded ? 1 : 0, 1)
        if coded {
            if kind == 1 { writer.write(0, 1) }
            writer.write(0, 3)
            writer.write(4, 5)
            if kind != 0 { writer.write(1, 3) }
            if kind == 2 { writer.write(1, 3) }
        }
        writer.stuff()
        return writer.bytes
    }

    @Test("A plane not coded repeats the picture before it")
    func notCoded() throws {
        let stream = try Fixtures.stream("lavc-4mv-fcode")
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        #expect(decoder.decode(Self.plane(kind: 1, coded: false, layer: decoder.layer)) == nil)
        _ = try #require(decoder.decode(stream.packets[0]))
        let second = try #require(decoder.decode(stream.packets[1]))
        #expect(decoder.decode(Self.plane(kind: 1, coded: false, layer: decoder.layer)) == second)
    }

    @Test("A predicted plane before any key picture, and a B-plane after only one, give nothing")
    func undecoded() throws {
        let stream = try Fixtures.stream("lavc-4mv-fcode")
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        #expect(decoder.decode(stream.packets[1]) == nil)
        let first = try #require(decoder.decode(stream.packets[0]))
        #expect(decoder.decode(Self.plane(kind: 2, coded: true, layer: decoder.layer)) == nil)
        let reference = try Fixtures.reference("lavc-4mv-fcode", width: 80, height: 64)
        #expect(Fixtures.Distance(first, reference[0]).decibels >= 50)
        let second = try #require(decoder.decode(stream.packets[1]))
        #expect(Fixtures.Distance(second, reference[1]).decibels >= 50)
    }

    @Test("A layer header of another size in the stream starts over at that size")
    func newLayer() throws {
        let odd = try Fixtures.stream("lavc-h263-odd")
        let decoder = try #require(MPEG4Decoder(configuration: odd.configuration))
        _ = try #require(decoder.decode(odd.packets[0]))
        let resync = try Fixtures.stream("lavc-resync")
        let reference = try Fixtures.reference("lavc-resync", width: 96, height: 64)
        // The first packet carries the stream's own layer header.
        for (packet, expected) in zip(resync.packets, reference) {
            let picture = try #require(decoder.decode(packet))
            #expect(Fixtures.Distance(picture, expected).decibels >= 50)
        }
        #expect((decoder.layer.width, decoder.layer.height) == (96, 64))
        #expect(decoder.concealedMacroblocks == 0)
    }

    /// A generator with a fixed seed, so a failing run repeats (SplitMix64).
    struct Seeded: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    /// Zeros in the middle of a video packet are no valid code, so its macroblocks are copied from
    /// the picture before, and decoding goes on from the next resync marker. (Bytes flipped at
    /// random mostly still read as valid codes, and decode to a wrong picture with nothing to tell.)
    @Test("A damaged video packet is concealed, and the packets after it still decode")
    func damagedPacket() throws {
        let stream = try Fixtures.stream("lavc-resync")
        let reference = try Fixtures.reference("lavc-resync", width: 96, height: 64)
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        var scores: [Double] = []
        for (number, packet) in stream.packets.enumerated() {
            var bytes = packet
            if number == 5 {
                bytes.replaceSubrange(
                    bytes.count / 2..<bytes.count / 2 + 12,
                    with: repeatElement(0, count: 12)
                )
            }
            let picture = try #require(decoder.decode(bytes))
            scores.append(Fixtures.Distance(picture, reference[number]).decibels)
        }
        #expect((1..<24).contains(decoder.concealedMacroblocks))
        #expect(scores[..<5].allSatisfy { $0 >= 50 })
    }

    @Test(
        "Damaged and cut packets never take the decoder down",
        arguments: MPEG4DecoderTests.fixtures
    )
    func fuzz(name: String) throws {
        let stream = try Fixtures.stream(name)
        var generator = Seeded(state: UInt64(name.utf8.reduce(0) { $0 &* 31 &+ Int($1) }.magnitude))
        for _ in 0..<60 {
            let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
            for packet in stream.packets {
                var bytes = packet
                switch Int.random(in: 0..<4, using: &generator) {
                case 0:
                    for _ in 0..<Int.random(in: 1...6, using: &generator) {
                        bytes[Int.random(in: 0..<bytes.count, using: &generator)] = .random(
                            in: 0...255,
                            using: &generator
                        )
                    }
                case 1:
                    bytes = Array(bytes.prefix(Int.random(in: 0...bytes.count, using: &generator)))
                case 2:
                    let start = Int.random(in: 0..<bytes.count, using: &generator)
                    for offset in start..<min(bytes.count, start + 16) {
                        bytes[offset] = .random(in: 0...255, using: &generator)
                    }
                default:
                    break
                }
                if let picture = decoder.decode(bytes) {
                    #expect(picture.luma.count == decoder.layer.width * decoder.layer.height)
                }
            }
        }
    }
}
