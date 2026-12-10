import Foundation
import Testing

@testable import VC1Video

/// B-pictures by the standard's own rules, worked by hand (PLAN.md §M44 ▸ Slice 5): where FFmpeg 9.1
/// is no reference, as for Figure 68, and where a fixture would not show which side of a bound a value
/// fell (docs/VC1-VIDEO.md ▸ B-pictures).
@Suite("VC-1 B-pictures")
struct VC1BidirectionalTests {
    /// A B-picture header of a 64 × 48 sequence with B-pictures and VSTRANSFORM off: FRMCNT, PTYPE 00,
    /// `fraction`, PQINDEX 4, HALFQP, MVMODE 1, DIRECTMB and SKIPMB inverted and row-skipped with no
    /// row coded, MVTAB, CBPTAB, TRANSACFRM and TRANSDCTAB.
    static func header(_ fraction: String) throws -> (VC1PictureHeader?, VC1Buffers) {
        let sequence = try Self.sequence()
        let buffers = VC1Buffers(sequence: sequence)
        return (
            Self.read("00 00 \(fraction) 00100 0 1 1010 000 1010 000 00 00 0 0", sequence, buffers),
            buffers
        )
    }

    static func sequence() throws -> VC1Sequence {
        var fields = VC1HeaderFields()
        fields.bFrames = 1
        fields.variableTransform = false
        return try #require(VC1Sequence(width: 64, height: 48, configuration: fields.bytes))
    }

    static func read(_ bits: String, _ sequence: VC1Sequence, _ buffers: VC1Buffers) -> VC1PictureHeader? {
        vc1Bits(bits).withUnsafeBytes { raw in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            return VC1PictureHeader(&reader, sequence: sequence, buffers: buffers)
        }
    }

    @Test(
        "BFRACTION gives Table 40's fractions and Figure 70's ScaleFactor; 1111111b is a BI-picture"
    )
    func fractions() throws {
        let codes: [(String, Int32)] = [
            ("000", 128), ("001", 85), ("010", 170), ("011", 64), ("100", 192), ("101", 51),
            ("110", 102),
            ("1110000", 153), ("1110001", 204), ("1110010", 43), ("1110011", 215), ("1110100", 37),
            ("1110101", 74), ("1110110", 111), ("1110111", 148), ("1111000", 185), ("1111001", 222),
            ("1111010", 32), ("1111011", 96), ("1111100", 160), ("1111101", 224)
        ]
        for (index, (code, factor)) in codes.enumerated() {
            let (read, buffers) = try Self.header(code)
            let header = try #require(read, "code \(code)")
            #expect(header.kind == .bidirectional && header.fraction == index + 1)
            #expect(
                VC1PictureHeader.scaleFactor(fraction: header.fraction) == factor,
                "code \(code)"
            )
            #expect(header.quantizer == 4 && header.inter?.quarterSample == true)
            // Every macroblock direct and skipped.
            #expect(buffers.fourVector[11] == 1 && buffers.skipped[0] == 1)
        }
        #expect(try Self.header("1111110").0 == nil)
    }

    @Test(
        "BMVTYPE: 0b is backward from 1/2 on and forward below it, 10b the other, 11b both (Table 57)"
    )
    func predictionTypes() {
        func read(_ bits: String, _ factor: Int32) -> VC1BidirectionalPicture.Prediction {
            vc1Bits(bits).withUnsafeBytes { raw in
                var reader = VC1BitReader(raw)
                defer { reader.free() }
                return VC1BidirectionalPicture.readPrediction(&reader, scaleFactor: factor)
            }
        }
        #expect(
            read("0", 128) == .backward && read("10", 128) == .forward && read("11", 128) == .interpolated
        )
        #expect(
            read("0", 85) == .forward && read("10", 85) == .backward && read("11", 85) == .interpolated
        )
    }

    @Test(
        "Figure 68 pulls an anchor's buffered vector to within 8 samples a macroblock, fraction kept"
    )
    func bufferedPullback() {
        // The bound is −8 and 32 in whole samples.
        Self.check(VC1BidirectionalPicture.pullBuffered, [
            Pull(-64, 0, -32), Pull(-65, 0, -29), Pull(-32, 0, -32), Pull(-33, 0, -29),
            Pull(40, 3, 32),
            Pull(35, 3, 35), Pull(39, 3, 35), Pull(-100, 1, -64), Pull(17, 1, 17)
        ])
    }

    /// A component, its macroblock's column or row, and what a pull-back across 4 macroblocks gives.
    struct Pull: CustomStringConvertible {
        let value: Int32
        let at: Int
        let pulled: Int32

        init(_ value: Int32, _ at: Int, _ pulled: Int32) {
            self.value = value
            self.at = at
            self.pulled = pulled
        }

        var description: String {
            "\(value) at \(at)"
        }
    }

    static func check(_ rule: (Int32, Int, Int) -> Int32, _ cases: [Pull]) {
        for pull in cases {
            #expect(rule(pull.value, pull.at, 4) == pull.pulled, "\(pull)")
        }
    }

    @Test(
        "a P-picture keeps its vectors through Figure 68, and a B-picture takes them through Figure 69"
    )
    func directVectors() throws {
        let sequence = try Self.sequence()
        let buffers = VC1Buffers(sequence: sequence)
        // A P-picture: FRMCNT, PTYPE 1, PQINDEX 4, HALFQP, MVMODE 1 (one vector), SKIPMB, MVTAB, CBPTAB,
        // TRANSACFRM and TRANSDCTAB; then a B-picture at 1/2.
        let predicted = try #require(
            Self.read("00 1 00100 0 1 1010 000 00 00 0 0", sequence, buffers)
        )
        let anchor = VC1PredictedPicture(
            buffers: buffers, frame: buffers.frames[1], reference: buffers.frames[0],
            header: predicted, inter: try #require(predicted.inter), rounding: 1, fastChroma: true
        )
        anchor.bufferDirect(
            VC1Vector(x: -65, y: 39),
            VC1MacroblockPlace(row: 2, column: 0, columns: 4)
        )
        #expect(buffers.direct[16] == -29 && buffers.direct[17] == 35)
        let header = try #require(
            Self.read("00 00 000 00100 0 1 1010 000 1010 000 00 00 0 0", sequence, buffers)
        )
        let picture = VC1BidirectionalPicture(
            picture: VC1PredictedPicture(
                buffers: buffers, frame: buffers.frames[2], reference: buffers.frames[0],
                header: header, inter: try #require(header.inter), rounding: 1, fastChroma: true
            ),
            backward: buffers.frames[1],
            fraction: header.fraction
        )
        buffers.direct[0] = -200
        buffers.direct[1] = 10
        buffers.direct[22] = 300
        buffers.direct[23] = 300
        let first = picture.directVectors(VC1MacroblockPlace(row: 0, column: 0, columns: 4))
        #expect(
            first.forward == VC1Vector(x: -60, y: 5) && first.backward == VC1Vector(x: 100, y: -5)
        )
        let last = picture.directVectors(VC1MacroblockPlace(row: 2, column: 3, columns: 4))
        #expect(
            last.forward == VC1Vector(x: 60, y: 60) && last.backward == VC1Vector(x: -150, y: -150)
        )
    }

    @Test("Figure 69 scales the buffered vector toward each anchor, then pulls it back")
    func directScaling() {
        func scale(_ value: Int32, _ factor: Int32, _ quarter: Bool) -> (Int32, Int32) {
            (
                VC1BidirectionalPicture.scaleDirect(value, factor: factor, quarter: quarter),
                VC1BidirectionalPicture.scaleDirect(value, factor: factor - 256, quarter: quarter)
            )
        }
        #expect(scale(10, 128, true) == (5, -5))
        #expect(scale(7, 85, true) == (2, -5))
        #expect(scale(10, 128, false) == (4, -6))
        #expect(scale(6, 192, false) == (4, -2))
        Self.check(
            VC1BidirectionalPicture.pullDirect,
            [Pull(-70, 0, -60), Pull(-50, 0, -50), Pull(70, 3, 60), Pull(-200, 1, -124)]
        )
    }

    @Test(
        "§8.4.5.8 pulls a predicted vector back in half quarter samples, and Figure 73 before prediction"
    )
    func pullbacks() {
        Self.check(
            VC1BidirectionalPicture.pullPredicted,
            [Pull(-40, 0, -28), Pull(30, 3, 28), Pull(-50, 1, -50), Pull(-70, 1, -60)]
        )
        Self.check(
            VC1BidirectionalPicture.pullCompensated,
            [Pull(-70, 0, -62), Pull(-64, 0, -64), Pull(70, 3, 66), Pull(67, 3, 67)]
        )
    }

    @Test(
        "Figure 72: chroma halves the luma vector, rounds a quarter of 3 up, and FASTUVMC moves odd to 0"
    )
    func chroma() {
        // Luma ±(3, 7, 2) to chroma ±(2, 4, 1) as it is, and ±(2, 6, 5) to ±(0, 2, 2) under FASTUVMC.
        for (fast, luma, chroma) in [(false, [3, 7, 2], [2, 4, 1]), (true, [2, 6, 5], [0, 2, 2])] {
            for (from, to) in zip(luma, chroma) {
                let vector = VC1Vector(x: Int32(from), y: Int32(-from))
                let expected = VC1Vector(x: Int32(to), y: Int32(-to))
                #expect(
                    VC1BidirectionalPicture.chromaVector(vector, fast: fast) == expected,
                    "\(from) \(fast)"
                )
            }
        }
    }
}

/// B-pictures decoded whole by the standard's rules where FFmpeg is no reference (range reduction), and
/// as they meet damage and missing anchors.
@Suite("VC-1 B-pictures decoded")
struct VC1BidirectionalDecodeTests {
    /// `b-main-bi`'s sequence with no loop filter, so a picture of whole-sample predictions is the
    /// anchors' samples as they are: main, overlap, RANGERED, VSTRANSFORM, MAXBFRAMES 7.
    static func rangeSequence() -> [UInt8] {
        var fields = VC1HeaderFields()
        fields.loopFilter = false
        fields.overlap = true
        fields.rangeReduction = true
        fields.bFrames = 7
        return fields.bytes
    }

    /// A B-picture of `rangeSequence()` whose every macroblock is direct and skipped: FRMCNT,
    /// RANGEREDFRM, PTYPE 00, BFRACTION 1/2, PQINDEX 4, HALFQP, MVMODE 1, DIRECTMB and SKIPMB all set,
    /// MVTAB, CBPTAB, TTMBF 0, TRANSACFRM and TRANSDCTAB. After an I-picture its vectors are 0, so it is
    /// the two anchors averaged.
    static func averaged(reduced: Bool) -> [UInt8] {
        vc1Bits("00 \(reduced ? 1 : 0) 00 000 00100 0 1 1010 000 1010 000 00 00 0 0 0")
    }

    static func averaging(
        _ first: VC1Picture,
        _ second: VC1Picture,
        _ map: (UInt8) -> UInt8 = { $0 }
    ) -> VC1Picture {
        func blend(_ one: [UInt8], _ other: [UInt8]) -> [UInt8] {
            zip(one, other).map { map(UInt8((Int($0) + Int($1) + 1) >> 1)) }
        }
        return VC1Picture(
            width: first.width, height: first.height, luma: blend(first.luma, second.luma),
            cb: blend(first.cb, second.cb), cr: blend(first.cr, second.cr)
        )
    }

    @Test("a B-picture predicts from the anchor before scaled to its own range, kept so (§8.4.4.14)")
    func range() throws {
        let stream = try VC1Fixtures.stream("b-main-bi")
        let configuration = Self.rangeSequence()
        var reducedKey = stream.frames[0] // an I-picture, RANGEREDFRM 0
        reducedKey[0] ^= 0x20
        func decoder() throws -> VC1Decoder {
            try #require(
                VC1Decoder(width: stream.width, height: stream.height, configuration: configuration)
            )
        }
        let up = VC1RangeTests.up, down = VC1RangeTests.down
        // The anchor before is not reduced and the B-picture is, as its anchor after is: the one before is
        // halved, and the B-picture shown doubled. A second such B-picture finds it halved already.
        var decoding = try decoder()
        let kept = try #require(decoding.decode(stream.frames[0]))
        #expect(decoding.decode(reducedKey) == VC1RangeTests.mapped(kept, luma: up, chroma: up))
        let halved = VC1RangeTests.mapped(kept, luma: down, chroma: down)
        let expected = Self.averaging(halved, kept, up)
        #expect(expected != Self.averaging(kept, kept, up))
        #expect(decoding.decode(Self.averaged(reduced: true)) == expected)
        #expect(decoding.decode(Self.averaged(reduced: true)) == expected)
        // The other way round: the anchor before reduced and the B-picture not, so the one before is
        // doubled, and the B-picture shown as it is.
        decoding = try decoder()
        _ = try #require(decoding.decode(reducedKey))
        _ = try #require(decoding.decode(stream.frames[0]))
        let doubled = VC1RangeTests.mapped(kept, luma: up, chroma: up)
        #expect(decoding.decode(Self.averaged(reduced: false)) == Self.averaging(doubled, kept))
        // Both the same: nothing is scaled.
        decoding = try decoder()
        _ = try #require(decoding.decode(stream.frames[0]))
        _ = try #require(decoding.decode(stream.frames[0]))
        #expect(decoding.decode(Self.averaged(reduced: false)) == kept)
        #expect(decoding.damagedPictures == 0)
    }

    @Test("a B-picture cut short is counted damaged, and the B-picture after it decodes whole")
    func cutShort() throws {
        let stream = try VC1Fixtures.stream("b-main-modes")
        let reference = try VC1Fixtures.reference(
            "b-main-modes",
            width: stream.width,
            height: stream.height
        )
        let decoder = try #require(stream.decoder())
        _ = try #require(decoder.decode(stream.frames[0]))
        _ = try #require(decoder.decode(stream.frames[1]))
        // Frames 2 and 3 are B-pictures, shown in the order of their times.
        let shown = stream.times.indices.sorted { (stream.times[$0], $0) < (stream.times[$1], $1) }
        let cut = try #require(
            decoder.decode(Array(stream.frames[2].prefix(stream.frames[2].count / 2)))
        )
        #expect(decoder.damagedPictures == 1)
        #expect(!VC1Difference(cut, reference[try #require(shown.firstIndex(of: 2))]).isNone)
        let next = try #require(decoder.decode(stream.frames[3]))
        #expect(VC1Difference(next, reference[try #require(shown.firstIndex(of: 3))]).isNone)
        #expect(decoder.damagedPictures == 1)
    }

    @Test("a B-picture with fewer than two anchors before it gives nothing, and none after a reset")
    func oneAnchor() throws {
        let stream = try VC1Fixtures.stream("b-main-bi")
        let decoder = try #require(
            VC1Decoder(
                width: stream.width,
                height: stream.height,
                configuration: Self.rangeSequence()
            )
        )
        #expect(decoder.decode(Self.averaged(reduced: false)) == nil)
        _ = try #require(decoder.decode(stream.frames[0]))
        #expect(decoder.decode(Self.averaged(reduced: false)) == nil)
        _ = try #require(decoder.decode(stream.frames[0]))
        #expect(decoder.decode(Self.averaged(reduced: false)) != nil)
        decoder.reset()
        _ = try #require(decoder.decode(stream.frames[0]))
        #expect(decoder.decode(Self.averaged(reduced: false)) == nil)
    }
}
