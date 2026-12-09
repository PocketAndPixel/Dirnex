import Foundation
import Testing

@testable import VC1Video

/// STRUCT_C (ST 421 Annex J.2, Table 263) from its fields, every one a value the decoder takes.
struct VC1HeaderFields {
    var profile = 4
    var loopFilter = true
    var reserved3 = 0
    var multiresolution = false
    var reserved4 = 1
    var fastChroma = true
    var extendedMotion = false
    var macroblockQuantizer = 0
    var variableTransform = true
    var reserved5 = 0
    var overlap = false
    var syncMarkers = false
    var rangeReduction = false
    var bFrames = 0
    var quantizer = 0
    var interpolation = false
    var reserved6 = 1

    var bytes: [UInt8] {
        let fields: [(Int, Int)] = [
            (profile, 4), (7, 3), (31, 5), (loopFilter ? 1 : 0, 1), (reserved3, 1),
            (multiresolution ? 1 : 0, 1), (reserved4, 1), (fastChroma ? 1 : 0, 1),
            (extendedMotion ? 1 : 0, 1),
            (macroblockQuantizer, 2), (variableTransform ? 1 : 0, 1), (reserved5, 1),
            (overlap ? 1 : 0, 1),
            (syncMarkers ? 1 : 0, 1), (rangeReduction ? 1 : 0, 1), (bFrames, 3), (quantizer, 2),
            (interpolation ? 1 : 0, 1), (reserved6, 1)
        ]
        let value = fields.reduce(UInt32(0)) { $0 << UInt32($1.1) | UInt32($1.0) }
        return [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> UInt32($0)) }
    }
}

/// Bytes from a string of `0` and `1`, spaces ignored, the last byte padded with zeros.
func vc1Bits(_ text: String) -> [UInt8] {
    let bits = text.filter { $0 == "0" || $0 == "1" }.map { $0 == "1" ? UInt8(1) : 0 }
    return stride(from: 0, to: bits.count, by: 8).map { start in
        (0..<8).reduce(UInt8(0)) { byte, offset in
            byte << 1 | (start + offset < bits.count ? bits[start + offset] : 0)
        }
    }
}

@Suite("VC-1 sequence and picture headers")
struct VC1HeaderTests {
    @Test("a main-profile header reads field by field")
    func mainProfile() throws {
        var fields = VC1HeaderFields()
        fields.extendedMotion = true
        fields.quantizer = 2
        fields.interpolation = true
        let sequence = try #require(
            VC1Sequence(width: 2560, height: 1440, configuration: fields.bytes)
        )
        #expect(sequence.profile == .main && sequence.loopFilter && sequence.extendedMotionVectors)
        #expect(
            sequence.quantizer == .nonUniform && sequence.frameInterpolation && sequence.variableTransform
        )
        #expect(sequence.unsupportedTool == nil)
        #expect(sequence.macroblockColumns == 160 && sequence.macroblockRows == 90)
        // Bytes after the four are not read: a fifth, as a Windows Media file's may carry, changes nothing.
        #expect(
            VC1Sequence(width: 2560, height: 1440, configuration: fields.bytes + [0xFF]) == sequence
        )
    }

    @Test("a simple-profile header, and the tools the simple profile cannot have")
    func simpleProfile() {
        var fields = VC1HeaderFields()
        fields.profile = 0
        fields.loopFilter = false
        #expect(VC1Sequence(width: 50, height: 38, configuration: fields.bytes)?.profile == .simple)
        fields.extendedMotion = true
        #expect(VC1Sequence(width: 50, height: 38, configuration: fields.bytes) == nil)
        fields.extendedMotion = false
        fields.fastChroma = false
        #expect(VC1Sequence(width: 50, height: 38, configuration: fields.bytes) == nil)
    }

    @Test("another profile, a reserved bit, DQUANT 3 or a size out of range is refused")
    func refused() {
        let good = VC1HeaderFields()
        var changes: [(inout VC1HeaderFields) -> Void] = [
            { $0.profile = 12 }, { $0.profile = 8 }, { $0.profile = 5 }, { $0.reserved3 = 1 },
            { $0.reserved4 = 0 }, { $0.reserved5 = 1 }, { $0.reserved6 = 0 },
            { $0.macroblockQuantizer = 3 }
        ]
        changes.append { _ in }
        for (index, change) in changes.enumerated() {
            var fields = good
            change(&fields)
            let parsed = VC1Sequence(width: 64, height: 48, configuration: fields.bytes)
            #expect((parsed == nil) == (index < changes.count - 1), "change \(index)")
        }
        #expect(VC1Sequence(width: 1, height: 48, configuration: good.bytes) == nil)
        #expect(VC1Sequence(width: 64, height: 8193, configuration: good.bytes) == nil)
        #expect(
            VC1Sequence(width: 64, height: 48, configuration: Array(good.bytes.prefix(3))) == nil
        )
    }

    @Test("the tools this decoder does not decode are named, and refused")
    func unsupported() {
        let cases: [(String, (inout VC1HeaderFields) -> Void)] = [
            ("multiresolution", { $0.multiresolution = true }),
            ("overlap smoothing", { $0.overlap = true }),
            ("range reduction", { $0.rangeReduction = true }),
            ("B-pictures", { $0.bFrames = 1 }),
            ("macroblock quantizers", { $0.macroblockQuantizer = 1 }),
            ("sync markers", { $0.syncMarkers = true })
        ]
        for (name, change) in cases {
            var fields = VC1HeaderFields()
            change(&fields)
            #expect(
                VC1Sequence(width: 64, height: 48, configuration: fields.bytes)?.unsupportedTool == name
            )
            #expect(!VC1Decoder.supports(width: 64, height: 48, configuration: fields.bytes))
            #expect(VC1Decoder(width: 64, height: 48, configuration: fields.bytes) == nil)
        }
        #expect(VC1Decoder.supports(width: 64, height: 48, configuration: VC1HeaderFields().bytes))
    }

    @Test("an I-picture header with every optional field")
    func everyField() throws {
        var fields = VC1HeaderFields()
        fields.extendedMotion = true
        fields.quantizer = 1
        fields.interpolation = true
        let sequence = try #require(VC1Sequence(width: 64, height: 48, configuration: fields.bytes))
        // INTERPFRM 1, FRMCNT 10, PTYPE 0, BF, PQINDEX 7, HALFQP 1, PQUANTIZER 0, MVRANGE 110,
        // TRANSACFRM 10, TRANSACFRM2 11, TRANSDCTAB 1.
        let header = Self.header(vc1Bits("1 10 0 1010101 00111 1 0 110 10 11 1"), sequence)
        #expect(header.picture?.kind == .intra && header.position == 26)
        let picture = try #require(header.picture)
        #expect(
            picture.quantizer == 7 && picture.quantizerIndex == 7 && picture.halfStep && !picture.uniform
        )
        #expect(picture.chromaCodingSet == 1 && picture.lumaCodingSet == 2 && picture.highMotionDC)
    }

    @Test("the implicit quantizer maps PQINDEX and reads no HALFQP above 8")
    func implicit() throws {
        let sequence = try #require(
            VC1Sequence(width: 64, height: 48, configuration: VC1HeaderFields().bytes)
        )
        // FRMCNT 00, PTYPE 0, BF, PQINDEX 29, TRANSACFRM 0, TRANSACFRM2 0, TRANSDCTAB 0.
        let high = try #require(Self.header(vc1Bits("00 0 0000000 11101 0 0 0"), sequence).picture)
        #expect(high.quantizer == 27 && !high.uniform && !high.halfStep)
        let low = try #require(Self.header(vc1Bits("00 0 0000000 01000 1 0 0 0"), sequence).picture)
        #expect(low.quantizer == 8 && low.uniform && low.halfStep)
        // PQINDEX 0 is reserved.
        #expect(Self.header(vc1Bits("00 0 0000000 00000 0 0 0"), sequence).picture == nil)
    }

    private static func header(_ bytes: [UInt8], _ sequence: VC1Sequence) -> (
        picture: VC1PictureHeader?, position: Int
    ) {
        bytes.withUnsafeBytes { raw in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            let picture = VC1PictureHeader(&reader, sequence: sequence)
            return (picture, reader.position)
        }
    }
}

@Suite("VC-1 transform, loop filter and codes")
struct VC1RuleTests {
    static let matrix: [[Int32]] = [
        [12, 12, 12, 12, 12, 12, 12, 12],
        [16, 15, 9, 4, -4, -9, -15, -16],
        [16, 6, -6, -16, -16, -6, 6, 16],
        [15, -4, -16, -9, 9, 16, 4, -15],
        [12, -12, -12, 12, 12, -12, -12, 12],
        [9, -16, 4, 15, -15, -4, 16, -9],
        [6, -16, 16, -6, -6, 16, -16, 6],
        [4, -9, 15, -16, 16, -15, 9, -4]
    ]

    @Test("the butterflies give the matrix product of §8.1.3.10, rounding and all")
    func transform() {
        var generator = SeededGenerator(seed: 0x5643_3154)
        let block = UnsafeMutablePointer<Int32>.allocate(capacity: 64)
        defer { block.deallocate() }
        for trial in 0..<500 {
            let input = (0..<64).map { index -> Int32 in
                let range: ClosedRange<Int32> = index == 0 ? 0...2047 : trial % 2 == 0 ? -2048...2047 : -40...40
                return Int32.random(in: range, using: &generator)
            }
            block.update(from: input, count: 64)
            VC1Transform.inverse8x8(block)
            #expect(
                Array(UnsafeBufferPointer(start: block, count: 64)) == Self.product(input),
                "trial \(trial)"
            )
        }
        block.initialize(repeating: 0, count: 64)
        block[0] = 1024
        VC1Transform.inverse8x8(block)
        #expect(UnsafeBufferPointer(start: block, count: 64).allSatisfy { $0 == 144 })
    }

    /// Rows `(D · T8 + 4) >> 3`, then columns `(T8' · E + C8 + 64) >> 7`, C8 being 1 in the last four rows.
    static func product(_ input: [Int32]) -> [Int32] {
        var rows = [Int32](repeating: 0, count: 64), out = rows
        for row in 0..<8 {
            for output in 0..<8 {
                let sum = (0..<8).reduce(Int32(0)) { $0 + input[row * 8 + $1] * matrix[$1][output] }
                rows[row * 8 + output] = (sum + 4) >> 3
            }
        }
        for column in 0..<8 {
            for output in 0..<8 {
                let sum = (0..<8).reduce(Int32(0)) { $0 + matrix[$1][output] * rows[$1 * 8 + column] }
                out[output * 8 + column] = (sum + (output >= 4 ? 1 : 0) + 64) >> 7
            }
        }
        return out
    }

    /// Two blocks side by side, 100 on the left and 104 on the right, with `row` set apart.
    static func filtered(quantizer: Int, oddRow: (Int, [UInt8])? = nil) -> [UInt8] {
        var plane = [UInt8](repeating: 0, count: 16 * 16)
        for row in 0..<16 {
            for column in 0..<16 {
                plane[row * 16 + column] = column < 8 ? 100 : 104
            }
        }
        if let (row, values) = oddRow {
            plane.replaceSubrange(row * 16..<row * 16 + 16, with: values)
        }
        plane.withUnsafeMutableBufferPointer { buffer in
            VC1LoopFilter.filterIntra(
                buffer.baseAddress!,
                stride: 16,
                width: 16,
                height: 16,
                quantizer: quantizer
            )
        }
        return plane
    }

    @Test("a step under PQUANT is softened by a sample on each side, worked by hand from Figure 82")
    func softened() {
        // a0 = (2·(100 − 104) − 5·(100 − 104) + 4) >> 3 = 2, a1 = a2 = 0, so d = −1 and clip = −2.
        let plane = Self.filtered(quantizer: 5)
        for row in 0..<16 {
            let line = Array(plane[row * 16..<row * 16 + 16])
            #expect(
                line == [UInt8](repeating: 100, count: 7) + [101, 103] + [UInt8](
                    repeating: 104,
                    count: 7
                )
            )
        }
    }

    @Test("a step of PQUANT or more is left alone")
    func leftAlone() {
        let plane = Self.filtered(quantizer: 2)
        #expect(plane == Self.filtered(quantizer: 1))
        #expect(plane[7] == 100 && plane[8] == 104)
    }

    @Test("a segment's third pair decides for all four")
    func thirdPair() {
        // Row 2, the first segment's third pair, steps from 0 to 200: no candidate, so rows 0 to 3 stay.
        let odd = [UInt8](repeating: 0, count: 8) + [UInt8](repeating: 200, count: 8)
        let plane = Self.filtered(quantizer: 5, oddRow: (2, odd))
        for row in [0, 1, 3] {
            #expect(plane[row * 16 + 7] == 100 && plane[row * 16 + 8] == 104, "row \(row)")
        }
        for row in 4..<8 {
            #expect(plane[row * 16 + 7] == 101 && plane[row * 16 + 8] == 103, "row \(row)")
        }
        // With the odd row second, the segment is filtered and the odd row's own pair is no candidate.
        let second = Self.filtered(quantizer: 5, oddRow: (1, odd))
        #expect(second[7] == 101 && second[16 + 7] == 0 && second[16 + 8] == 200)
    }

    @Test("a code reads its symbols through both levels of its table, and bits no code holds as -1")
    func code() {
        // 0, 10, 110, 1110 and 11110: a root of 2 bits leaves the last three to second tables.
        let code = VC1Code(
            codes: [0, 0b10, 0b110, 0b1110, 0b11110],
            lengths: [1, 2, 3, 4, 5],
            rootBits: 2
        )
        let bytes = vc1Bits("0 10 110 1110 11110 11111")
        bytes.withUnsafeBytes { raw in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            #expect((0..<5).map { _ in code.read(&reader) } == [0, 1, 2, 3, 4])
            #expect(reader.position == 15)
            #expect(code.read(&reader) == -1)
        }
    }
}
