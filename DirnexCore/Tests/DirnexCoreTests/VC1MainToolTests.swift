import Foundation
import Testing

@testable import VC1Video

/// Slice 5's main-profile tools by the standard's own rules, worked by hand (PLAN.md §M44 ▸ Slice 5):
/// VOPDQUANT and MQUANT, coefficient scaling, intensity compensation's tables, the overlap filter,
/// and range reduction where FFmpeg 9.1 is no reference (docs/VC1-VIDEO.md ▸ Range reduction).
@Suite("VC-1 main-profile tools")
struct VC1MainToolTests {
    /// Runs `body` over a reader of `bits`, giving its result and the bits it read.
    private static func reading<T>(_ bits: String, _ body: (inout VC1BitReader) -> T) -> (T, Int) {
        vc1Bits(bits).withUnsafeBytes { raw in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            let value = body(&reader)
            return (value, reader.position)
        }
    }

    private static func vopdquant(_ bits: String, mode: Int = 1, quantizer: Int = 10)
        -> (VC1MacroblockQuantizer?, Int) {
        reading(bits) { VC1MacroblockQuantizer(&$0, mode: mode, quantizer: quantizer) }
    }

    /// VOPDQUANT's bits under a DQUANT, and the profile, ALTPQUANT and length they give at PQUANT 10.
    private struct Header {
        let bits: String
        let mode: Int
        let profile: VC1MacroblockQuantizer.Profile
        let alternate: Int
        let length: Int
    }

    @Test("VOPDQUANT reads each profile, edge and ALTPQUANT of Tables 24 and 43 to 45")
    func vopdquant() {
        let cases = [
            Header(bits: "0", mode: 1, profile: .none, alternate: 0, length: 1), // DQUANTFRM 0
            Header(bits: "1 00 011", mode: 1, profile: .edges(15), alternate: 14, length: 6), // all four, PQDIFF 3
            Header(bits: "1 01 10 111 00101", mode: 1, profile: .edges(12), alternate: 5, length: 13), // ABSPQ 5
            Header(bits: "1 01 11 000", mode: 1, profile: .edges(9), alternate: 11, length: 8), // bottom and left
            Header(bits: "1 10 01 000", mode: 1, profile: .edges(2), alternate: 11, length: 8), // the top edge
            Header(bits: "1 10 10 000", mode: 1, profile: .edges(4), alternate: 11, length: 8), // the right edge
            Header(bits: "1 11 1 110", mode: 1, profile: .bilevel, alternate: 17, length: 7), // DQBILEVEL 1
            Header(bits: "1 11 0", mode: 1, profile: .any, alternate: 0, length: 4), // DQBILEVEL 0: no PQDIFF
            Header(bits: "010", mode: 2, profile: .edges(15), alternate: 13, length: 3) // DQUANT 2: no DQUANTFRM
        ]
        for header in cases {
            let (read, at) = Self.vopdquant(header.bits, mode: header.mode)
            #expect(
                read?.profile == header.profile && read?.alternate == header.alternate,
                "\(header.bits)"
            )
            #expect(at == header.length, "\(header.bits)")
        }
        // ALTPQUANT outside 1 to 31: ABSPQ 0, or PQUANT 28 + PQDIFF 4 + 1.
        #expect(Self.vopdquant("1 00 111 00000").0 == nil)
        #expect(Self.vopdquant("1 00 100", quantizer: 28).0 == nil)
    }

    @Test("MQUANT: ALTPQUANT on the profile's edges, MQDIFF's bit, or MQDIFF and ABSMQ (Figure 29)")
    func macroblockQuantizer() throws {
        func step(_ quantizer: VC1MacroblockQuantizer, _ bits: String = "", row: Int, column: Int)
            -> (VC1Step?, Int) {
            let place = VC1MacroblockPlace(row: row, column: column, columns: 4)
            return Self.reading(bits) { quantizer.macroblock(&$0, quantizer: 10, at: place, rows: 3) }
        }
        let pquant = VC1Step(quantizer: 10, derived: false)
        let corner = try #require(Self.vopdquant("1 01 10 111 00101").0) // right and bottom, at 5
        let alternate = VC1Step(quantizer: 5, derived: true)
        #expect(step(corner, row: 0, column: 0).0 == pquant)
        #expect(step(corner, row: 0, column: 3).0 == alternate)
        #expect(step(corner, row: 2, column: 0).0 == alternate)
        #expect(
            step(corner, row: 1, column: 2).0 == pquant && step(corner, row: 1, column: 2).1 == 0
        )
        let bilevel = try #require(Self.vopdquant("1 11 1 110").0) // ALTPQUANT 17
        let any = try #require(Self.vopdquant("1 11 0").0)
        // Each MQDIFF, and the MQUANT it gives and its length; MQDIFF 0 is still derived from
        // VOPDQUANT, so it takes no HALFQP (§8.1.3.8).
        let bits = ["1", "0", "011", "000", "110", "111 00011", "111 00000"]
        let expected: [VC1Step?] = [
            VC1Step(quantizer: 17, derived: true), pquant, VC1Step(quantizer: 13, derived: true),
            VC1Step(quantizer: 10, derived: true), VC1Step(quantizer: 16, derived: true),
            VC1Step(quantizer: 3, derived: true), nil
        ]
        for (index, (code, quantizer)) in zip(bits, expected).enumerated() {
            let (read, at) = step(index < 2 ? bilevel : any, code, row: 1, column: 1)
            #expect(read == quantizer, "\(code)")
            #expect(quantizer == nil || at == code.count(where: { $0 != " " }), "\(code)")
        }
    }

    @Test("DQScale is Table 74, and a predictor is scaled only between different steps (§8.1.3.9)")
    func rescale() {
        for (index, value) in [
            (1, 262_144),
            (3, 87381),
            (7, 37449),
            (29, 9039),
            (40, 6554),
            (63, 4161)
        ] {
            #expect(VC1Rescale.dqScale[index] == Int32(value), "DQScale[\(index)]")
        }
        // (5 · 7 · 20165 + 0x20000) >> 18 = 3, and −574703 >> 18 = −3.
        #expect(VC1Rescale.scale(5, from: 7, to: 13) == 3)
        #expect(VC1Rescale.scale(-5, from: 7, to: 13) == -3)
        #expect(VC1Rescale.scale(37, from: 9, to: 9) == 37)
        #expect(VC1Rescale.scale(100, from: 13, to: 7) == 186)
    }

    @Test("intensity compensation's tables, worked from Figure 67")
    func intensityTables() {
        // LUMSCALE 32 and LUMSHIFT 0: iScale 64 and iShift 0, both tables the identity.
        let identity = (0..<256).map { UInt8($0) }
        #expect(VC1Intensity(scale: 32, shift: 0).table == identity + identity)
        // LUMSCALE 0 and LUMSHIFT 0: iScale −64 and iShift 255 · 64, so LUTY gives 255 − i and LUTUV
        // (16416 − 64i) >> 6, 256 − i but 255 at most.
        let inverted = VC1Intensity(scale: 0, shift: 0).table
        #expect(Array(inverted.prefix(256)) == (0..<256).map { UInt8(255 - $0) })
        #expect(Array(inverted.suffix(256)) == (0..<256).map { UInt8(min(256 - $0, 255)) })
        // LUMSCALE 32 and LUMSHIFT 33: iShift 33 · 64 − 4096, so (64 · 100 − 1952) >> 6 = 69.
        let shifted = VC1Intensity(scale: 32, shift: 33).table
        #expect(shifted[100] == 69 && shifted[10] == 0 && shifted[256 + 100] == 100)
        // LUMSCALE 0 and LUMSHIFT 40: iShift 255 · 64 − 40 · 128 + 128 · 64 = 19392, so (19424 − 6400) >> 6.
        #expect(VC1Intensity(scale: 0, shift: 40).table[100] == 203)
        // LUMSCALE 20 and LUMSHIFT 10: (52i + 672) >> 6, and LUTUV (52(i − 128) + 8224) >> 6.
        let faded = VC1Intensity(scale: 20, shift: 10).table
        #expect(faded[200] == 173 && faded[256 + 200] == 187 && faded[256 + 0] == 24)
    }

    @Test(
        "overlap smoothing rounds by row and column number, and moves two samples each side (§8.5)"
    )
    func overlapFilter() {
        // Two blocks side by side, 0 and 4: rows numbered 1, 3, 5 and 7 round by r0 = 4 and r1 = 3,
        // giving (0 + 4 + 4) >> 3 = 1, (0 + 0 + 4 + 4 + 3) >> 3 = 1, (28 − 4 + 4) >> 3 = 3 and
        // (28 + 3) >> 3 = 3; rows 2, 4, 6 and 8 by 3 and 4, giving 0, 1, 3 and 4. Then 128 more.
        var samples = [Int16](repeating: 0, count: 128), plane = [UInt8](repeating: 0, count: 128)
        for row in 0..<8 {
            for column in 8..<16 {
                samples[row * 16 + column] = 4
            }
        }
        samples.withUnsafeMutableBufferPointer { signed in
            VC1Overlap.smooth(signed.baseAddress!, into: &plane, columns: 2, rows: 1, intra: nil)
        }
        #expect(Array(plane[4..<12]) == [128, 128, 129, 129, 131, 131, 132, 132])
        #expect(Array(plane[20..<28]) == [128, 128, 128, 129, 131, 132, 132, 132])
        // A block over another, 0 above 4: the same numbers down each column, rounded by column.
        var stacked = [Int16](repeating: 0, count: 128)
        for index in 64..<128 {
            stacked[index] = 4
        }
        stacked.withUnsafeMutableBufferPointer { signed in
            VC1Overlap.smooth(signed.baseAddress!, into: &plane, columns: 1, rows: 2, intra: nil)
        }
        let first: [UInt8] = (4..<12).map { plane[$0 * 8] }, second: [UInt8] = (4..<12).map { plane[
            $0 * 8 + 1
        ] }
        #expect(first == [128, 128, 129, 129, 131, 131, 132, 132])
        #expect(second == [128, 128, 128, 129, 131, 132, 132, 132])
    }

    @Test(
        "in a P-picture only edges between two intra blocks are smoothed, and only intra blocks written"
    )
    func overlapIntraOnly() {
        // Three blocks in a row, 0, 4 and 40: intra, intra and inter.
        var samples = [Int16](repeating: 0, count: 192), plane = [UInt8](repeating: 7, count: 192)
        for row in 0..<8 {
            for column in 8..<24 {
                samples[row * 24 + column] = column < 16 ? 4 : 40
            }
        }
        let intra: [UInt8] = [VC1Edges.intra, VC1Edges.intra | VC1Edges.coded, VC1Edges.coded]
        samples.withUnsafeMutableBufferPointer { signed in
            VC1Overlap.smooth(signed.baseAddress!, into: &plane, columns: 3, rows: 1, intra: intra)
        }
        // The first edge moved as in the test above. The second, to an inter block, did not, or its
        // step to 40 would have pulled the 4s up, and the inter block kept its 7s.
        #expect(Array(plane[4..<12]) == [128, 128, 129, 129, 131, 131, 132, 132])
        let untouched: [UInt8] = [132, 132, 132, 132, 7, 7, 7, 7, 7, 7, 7, 7]
        #expect(Array(plane[12..<24]) == untouched)
    }
}

/// Range reduction and intensity compensation in the decoder, through P-pictures whose every
/// macroblock is skipped with a zero vector: such a picture repeats its reference as the reference
/// stands once range reduction and intensity compensation have changed it, so each result is the
/// standard's formulas applied to a picture decoded before. FFmpeg 9.1 halves the reference of every
/// range-reduced P-picture and filters a range-reduced I-picture as shown (docs/VC1-VIDEO.md ▸ Range
/// reduction), so these are the cases its fixtures could not hold.
@Suite("VC-1 range reduction and intensity compensation")
struct VC1RangeTests {
    /// A skipped P-picture of `p-main-range`'s sequence (64 × 48, MVRANGE, VSTRANSFORM and RANGERED):
    /// FRMCNT 00, RANGEREDFRM, PTYPE 1, PQINDEX 4, HALFQP 0, MVRANGE 0, then MVMODE 1 (one vector), or
    /// 0001 and MVMODE2 1 with LUMSCALE and LUMSHIFT; SKIPMB inverted and row-skipped with no row
    /// coded; MVTAB, CBPTAB, TTMBF, TRANSACFRM and TRANSDCTAB 0.
    static func skipped(reduced: Bool, intensity: VC1Intensity? = nil) -> [UInt8] {
        func binary(_ value: Int) -> String {
            String(repeating: "0", count: 6 - String(value, radix: 2).count) + String(
                value,
                radix: 2
            )
        }
        let mode = intensity.map { "0001 1 \(binary($0.scale)) \(binary($0.shift))" } ?? "1"
        return vc1Bits("00 \(reduced ? 1 : 0) 1 00100 0 0 \(mode) 1 010 000 00 00 0 0 0")
    }

    static func mapped(_ picture: VC1Picture, luma: (UInt8) -> UInt8, chroma: (UInt8) -> UInt8) -> VC1Picture {
        VC1Picture(
            width: picture.width, height: picture.height, luma: picture.luma.map(luma),
            cb: picture.cb.map(chroma), cr: picture.cr.map(chroma)
        )
    }

    /// §8.1.1.4 and §8.3.4.11.
    static func up(_ value: UInt8) -> UInt8 {
        UInt8(min(max((Int(value) - 128) * 2 + 128, 0), 255))
    }

    static func down(_ value: UInt8) -> UInt8 {
        UInt8(((Int(value) - 128) >> 1) + 128)
    }

    @Test("a reference is scaled only when its range differs from the P-picture's, and stays scaled")
    func referenceRange() throws {
        let stream = try VC1Fixtures.stream("p-main-range")
        let decoder = try #require(stream.decoder())
        let start = try #require(decoder.decode(stream.frames[2])) // an I-picture, RANGEREDFRM 0
        // Reduced, the reference is halved and the picture shown doubled; reduced again, nothing is
        // scaled, where halving again would lose another bit; not reduced, the reference is doubled.
        let expected = Self.mapped(
            start,
            luma: { Self.up(Self.down($0)) },
            chroma: { Self.up(Self.down($0)) }
        )
        #expect(expected != start)
        for (index, reduced) in [true, true, false, false, true].enumerated() {
            #expect(decoder.decode(Self.skipped(reduced: reduced)) == expected, "picture \(index)")
        }
        #expect(decoder.damagedPictures == 0)
    }

    @Test(
        "a range-reduced I-picture is shown doubled, and a P-picture after it predicts from it as kept"
    )
    func reducedIntra() throws {
        let stream = try VC1Fixtures.stream("p-main-range")
        let decoder = try #require(stream.decoder())
        let shown = try #require(decoder.decode(stream.frames[0])) // RANGEREDFRM 1
        #expect(decoder.decode([]) == shown)
        // Reduced too, the reconstruction is predicted from as it is and shown doubled again; not
        // reduced, it is doubled first. Either way the picture is the one shown.
        #expect(decoder.decode(Self.skipped(reduced: true)) == shown)
        #expect(decoder.decode(Self.skipped(reduced: false)) == shown)
        // Its reconstruction is the picture shown halved back, since it kept within 64 to 191; a decoder
        // that never doubled the reference would show that.
        let kept = Self.mapped(shown, luma: { ($0 >> 1) &+ 64 }, chroma: { ($0 >> 1) &+ 64 })
        let fresh = try #require(stream.decoder())
        _ = fresh.decode(stream.frames[0])
        _ = fresh.decode(Self.skipped(reduced: true))
        #expect(fresh.decode(Self.skipped(reduced: true)) != kept)
    }

    @Test(
        "the loop filter works on the reconstruction, which a range-reduced I-picture shows doubled"
    )
    func filteredRange() throws {
        let stream = try VC1Fixtures.stream("p-main-range")
        var fields = VC1HeaderFields()
        fields.loopFilter = false
        fields.fastChroma = false
        fields.extendedMotion = true
        fields.rangeReduction = true
        try #require(fields.bytes == stream.configuration)
        fields.loopFilter = true
        func decode(_ frame: [UInt8], filtered: Bool) throws -> VC1Picture {
            let configuration = filtered ? fields.bytes : stream.configuration
            let decoder = try #require(
                VC1Decoder(width: 64, height: 48, configuration: configuration)
            )
            return try #require(decoder.decode(frame))
        }
        var plain = stream.frames[0]
        plain[0] ^= 0x20 // RANGEREDFRM 0
        let filtered = try decode(plain, filtered: true)
        #expect(filtered != (try decode(plain, filtered: false)))
        let reduced = try decode(stream.frames[0], filtered: true)
        #expect(reduced == Self.mapped(filtered, luma: Self.up, chroma: Self.up))
    }

    @Test("intensity compensation remaps the reference before the picture predicts from it (§8.3.8)")
    func intensity() throws {
        let stream = try VC1Fixtures.stream("p-main-range")
        let decoder = try #require(stream.decoder())
        let start = try #require(decoder.decode(stream.frames[2]))
        // LUMSCALE 32 and LUMSHIFT 0 change nothing; LUMSCALE 0 and LUMSHIFT 0 turn luma to 255 − Y
        // and chroma to 256 − C, 255 at most (Figure 67).
        #expect(
            decoder.decode(
                Self.skipped(reduced: false, intensity: VC1Intensity(scale: 32, shift: 0))
            ) == start
        )
        let inverted = Self.mapped(
            start,
            luma: { 255 - $0 },
            chroma: { UInt8(min(256 - Int($0), 255)) }
        )
        #expect(
            decoder.decode(Self.skipped(reduced: false, intensity: VC1Intensity(scale: 0, shift: 0))) == inverted
        )
        #expect(decoder.damagedPictures == 0)
    }
}
