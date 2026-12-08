import Testing

@testable import MPEG4Video

/// The MPEG-4 decoder's arithmetic rules that move a coefficient by one (PLAN.md §M43 ▸ Slice 2).
/// After the IDCT that is an eighth of a level, which no comparison of pictures can tell from two
/// IDCTs' rounding, so each rule is pinned here instead.
@Suite("MPEG-4 picture rules")
struct MPEG4PictureRulesTests {
    @Test(
        "H.263 dequantises to QP × (2|level| + 1), less one at an even QP, signed and clipped",
        arguments: [
            (3, 7, 49), (3, 8, 55), (-3, 7, -49), (-3, 8, -55), (1, 1, 3), (2000, 31, 2047),
            (-2000, 31, -2048)
        ]
    )
    func h263(level: Int, quantiser: Int, expected: Int) {
        #expect(PictureDecoder.h263(level, negative: level < 0, quantiser) == expected)
    }

    @Test(
        "MPEG intra dequantises to level × W × QP / 8, toward zero",
        arguments: [
            (3, 17, 12, 76),
            (-3, 17, 12, -76),
            (1, 16, 1, 2),
            (-1, 9, 1, -1),
            (-200, 80, 31, -2048)
        ]
    )
    func mpegIntra(level: Int, weight: Int, quantiser: Int, expected: Int) {
        #expect(PictureDecoder.mpegIntra(level, weight, quantiser) == expected)
    }

    @Test(
        "MPEG inter dequantises to (2|level| + 1) × W × QP / 16, toward zero and alike in both signs",
        arguments: [(3, 17, 12, 89), (1, 16, 1, 3), (1, 15, 1, 2), (300, 80, 31, 2047)]
    )
    func mpegInter(level: Int, weight: Int, quantiser: Int, expected: Int) {
        #expect(PictureDecoder.mpegInter(level, weight, quantiser, negative: false) == expected)
        let negative = PictureDecoder.mpegInter(level, weight, quantiser, negative: true)
        #expect(negative == (expected == 2047 ? -2048 : -expected))
    }

    @Test(
        "Mismatch control moves the last coefficient toward odd when the sum is even",
        arguments: [(4, 0, 1), (4, 3, 2), (4, -1, -2), (4, 6, 7), (0, 0, 1), (5, 0, 0), (-3, 2, 2)]
    )
    func mismatch(sum: Int, last: Int16, expected: Int16) {
        let block = UnsafeMutablePointer<Int16>.allocate(capacity: 64)
        defer { block.deallocate() }
        block.initialize(repeating: 0, count: 64)
        block[63] = last
        let moved = PictureDecoder.controlMismatch(block, sum: sum)
        #expect(block[63] == expected)
        #expect(moved == (sum & 1 == 0))
    }

    @Test("The DC scaler follows QP in four bands")
    func dcScaler() {
        let quantisers = [1, 4, 5, 8, 9, 24, 25, 31]
        let luma = [8, 8, 10, 16, 17, 32, 34, 46], chroma = [8, 8, 9, 10, 11, 18, 19, 25]
        #expect(quantisers.map { PictureDecoder.dcScaler($0, luma: true) } == luma)
        #expect(quantisers.map { PictureDecoder.dcScaler($0, luma: false) } == chroma)
    }
}
