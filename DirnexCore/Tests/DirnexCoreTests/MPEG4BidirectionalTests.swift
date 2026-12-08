import Foundation
import Testing

@testable import MPEG4Video

/// B-pictures beyond what a comparison with FFmpeg shows (PLAN.md §M43 ▸ Slice 3, docs/MPEG4-VIDEO.md
/// ▸ B-pictures).
///
/// A B-picture is no reference, so a rule that moves its samples by one level never grows. Rounding
/// halves down when averaging, or predicting half-pels with rounding type 1, left every B-picture of
/// the fixtures above 50 dB (2026-12-08). So B-planes made by hand, between two of a fixture's key
/// pictures as decoded here, pin those rules sample for sample.
@Suite("MPEG-4 decoder B-pictures")
struct MPEG4BidirectionalTests {
    typealias Fixtures = MPEG4DecoderTests
    typealias Writer = MPEG4DecoderStreamTests.BitWriter

    /// A decoder holding two of `lavc-intra-dquant`'s key pictures as its references, and the two:
    /// the first at tick 0 and the third at tick 2, so a B-plane at tick 1 lies between them.
    static func references() throws -> (MPEG4Decoder, (past: MPEG4Picture, future: MPEG4Picture)) {
        let stream = try Fixtures.stream("lavc-intra-dquant")
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        let past = try #require(decoder.decode(stream.packets[0]))
        let future = try #require(decoder.decode(stream.packets[2]))
        return (decoder, (past, future))
    }

    /// A B-plane at `tick` with both f_codes 1 and the quantiser at 4, whose macroblocks `body`
    /// writes, `column` running across each row.
    static func plane(
        _ layer: MPEG4Layer,
        tick: Int = 1,
        body: (inout Writer, _ column: Int) -> Void
    ) -> [UInt8] {
        var writer = Writer()
        writer.write(0x1B6, 32)
        writer.write(2, 2)
        writer.write(0, 1)
        writer.write(1, 1)
        writer.write(tick, layer.timeIncrementBits)
        writer.write(1, 1)
        writer.write(1, 1)
        writer.write(0, 3)
        writer.write(4, layer.quantPrecision)
        writer.write(1, 3)
        writer.write(1, 3)
        for number in 0..<layer.macroblockColumns * layer.macroblockRows {
            body(&writer, number % layer.macroblockColumns)
        }
        writer.stuff()
        return writer.bytes
    }

    /// Every macroblock direct, with no delta and nothing coded: `modb` 1.
    static func direct(_ layer: MPEG4Layer) -> [UInt8] {
        plane(layer) { writer, _ in writer.write(1, 1) }
    }

    /// Each plane of `picture` against what `expected` makes of the references' same plane.
    static func check(
        _ picture: MPEG4Picture,
        _ past: MPEG4Picture,
        _ future: MPEG4Picture,
        _ expected: (_ past: [UInt8], _ future: [UInt8], _ width: Int) -> [UInt8]
    ) {
        let chromaWidth = (picture.width + 1) / 2
        #expect(picture.luma == expected(past.luma, future.luma, picture.width))
        #expect(picture.cb == expected(past.cb, future.cb, chromaWidth))
        #expect(picture.cr == expected(past.cr, future.cr, chromaWidth))
    }

    @Test("Direct mode with nothing coded averages the two references, a half rounding up")
    func average() throws {
        let (decoder, (past, future)) = try Self.references()
        let picture = try #require(decoder.decode(Self.direct(decoder.layer)))
        Self.check(picture, past, future) { past, future, _ in
            zip(past, future).map { UInt8((Int($0) + Int($1) + 1) >> 1) }
        }
    }

    /// Forward macroblocks with no pattern (`modb` 01, type `0001`) and the vector (1, 0): a motion
    /// code of +1 (`010`) at the start of each row, where the prediction goes back to zero, and of
    /// 0 (`1`) after it. The chroma vector of a luma one of 1 is a half-pel too.
    @Test("A half-pel step predicts with rounding type 0, a half rounding up")
    func halfPel() throws {
        let (decoder, (past, future)) = try Self.references()
        let plane = Self.plane(decoder.layer) { writer, column in
            writer.write(0b01, 2)
            writer.write(0b0001, 4)
            if column == 0 { writer.write(0b010, 3) } else { writer.write(1, 1) }
            writer.write(1, 1)
        }
        let picture = try #require(decoder.decode(plane))
        Self.check(picture, past, future) { past, _, width in
            past.indices.map { index in
                let right = index % width == width - 1 ? index : index + 1
                return UInt8((Int(past[index]) + Int(past[right]) + 1) >> 1)
            }
        }
    }

    /// Backward macroblocks with no pattern and a zero vector (`modb` 01, type `001`, two codes of
    /// 0).
    @Test("A backward macroblock predicts from the future reference")
    func backward() throws {
        let (decoder, (past, future)) = try Self.references()
        let plane = Self.plane(decoder.layer) { writer, _ in
            writer.write(0b01, 2)
            writer.write(0b001, 3)
            writer.write(0b11, 2)
        }
        let picture = try #require(decoder.decode(plane))
        Self.check(picture, past, future) { _, future, _ in future }
    }

    @Test("A B-plane gives nothing without two references, as after reset()")
    func needsTwoReferences() throws {
        let stream = try Fixtures.stream("lavc-intra-dquant")
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        let plane = Self.direct(decoder.layer)
        #expect(decoder.decode(plane) == nil)
        _ = try #require(decoder.decode(stream.packets[0]))
        #expect(decoder.decode(plane) == nil)
        _ = try #require(decoder.decode(stream.packets[2]))
        #expect(decoder.decode(plane) != nil)
        decoder.reset()
        #expect(decoder.decode(plane) == nil)
        _ = try #require(decoder.decode(stream.packets[4]))
        #expect(decoder.decode(plane) == nil)
    }

    @Test(
        "A B-plane not strictly between its references in time gives nothing",
        arguments: [0, 2, 3]
    )
    func outOfOrder(tick: Int) throws {
        let (decoder, _) = try Self.references()
        let plane = Self.plane(decoder.layer, tick: tick) { writer, _ in writer.write(1, 1) }
        #expect(decoder.decode(plane) == nil)
    }

    @Test("A B-plane with nothing coded repeats the past reference")
    func notCoded() throws {
        let (decoder, (past, _)) = try Self.references()
        let plane = MPEG4DecoderStreamTests.plane(kind: 2, coded: false, layer: decoder.layer)
        #expect(decoder.decode(plane) == past)
    }

    /// A B-picture is no reference, so the damage stays in the one picture, whichever packet takes
    /// it.
    @Test("Zeros in a B-picture's packet are concealed in that picture alone")
    func damage() throws {
        let stream = try Fixtures.stream("lavc-bframes-resync")
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        let reference = try Fixtures.reference("lavc-bframes-resync", width: 96, height: 64)
        var packets = stream.packets
        let damaged = try #require(
            packets.indices.first { $0 > 3 && Fixtures.codingType(packets[$0]) == 2 }
        )
        let middle = packets[damaged].count / 2
        packets[damaged].replaceSubrange(middle..<middle + 12, with: repeatElement(0, count: 12))
        let pictures = Fixtures.showingOrder(packets, decoder)
        try #require(pictures.count == reference.count)
        let scores = zip(pictures, reference).map { Fixtures.Distance($0, $1).decibels }
        #expect((1..<24).contains(decoder.concealedMacroblocks))
        #expect(scores.filter { $0 < 50 }.count == 1, "\(scores)")
    }
}
