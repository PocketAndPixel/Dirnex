// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The inverse transform and ▸ The smaller
// transforms); nothing here is FFmpeg's.

/// VC-1's inverse transform (ST 421 Annex A): exact in integers, so any decoder gives the same samples.
enum VC1Transform {
    /// The 8-point inverse of `x` at `stride` apart (Figure 157's matrix, transposed), in place: the
    /// even half `12·(x0 ± x4)` and `16·x2 ± 6·x6`, and the odd half's four sums. The first four
    /// outputs are rounded as `(y + low) >> shift`, the last four as `(y + high) >> shift`.
    @inline(__always)
    private static func inverse8(
        _ x: UnsafeMutablePointer<Int32>,
        _ stride: Int,
        low: Int32,
        high: Int32,
        shift: Int32
    ) {
        let x0 = x[0], x1 = x[stride], x2 = x[2 &* stride], x3 = x[3 &* stride]
        let x4 = x[4 &* stride], x5 = x[5 &* stride], x6 = x[6 &* stride], x7 = x[7 &* stride]
        let even0 = 12 &* (x0 &+ x4), even1 = 12 &* (x0 &- x4)
        let even2 = 16 &* x2 &+ 6 &* x6, even3 = 6 &* x2 &- 16 &* x6
        let a0 = even0 &+ even2, a1 = even1 &+ even3, a2 = even1 &- even3, a3 = even0 &- even2
        let b0 = 16 &* x1 &+ 15 &* x3 &+ 9 &* x5 &+ 4 &* x7
        let b1 = 15 &* x1 &- 4 &* x3 &- 16 &* x5 &- 9 &* x7
        let b2 = 9 &* x1 &- 16 &* x3 &+ 4 &* x5 &+ 15 &* x7
        let b3 = 4 &* x1 &- 9 &* x3 &+ 15 &* x5 &- 16 &* x7
        x[0] = (a0 &+ b0 &+ low) &>> shift
        x[stride] = (a1 &+ b1 &+ low) &>> shift
        x[2 &* stride] = (a2 &+ b2 &+ low) &>> shift
        x[3 &* stride] = (a3 &+ b3 &+ low) &>> shift
        x[4 &* stride] = (a3 &- b3 &+ high) &>> shift
        x[5 &* stride] = (a2 &- b2 &+ high) &>> shift
        x[6 &* stride] = (a1 &- b1 &+ high) &>> shift
        x[7 &* stride] = (a0 &- b0 &+ high) &>> shift
    }

    /// Transforms the 8×8 coefficients in `block`, row × 8 + column, into residuals in place: each
    /// row `(D·T8 + 4) >> 3`, then each column `(T8'·E + C8 + 64) >> 7`, where C8 adds 1 to the last
    /// four rows (Figure 159).
    static func inverse8x8(_ block: UnsafeMutablePointer<Int32>) {
        for row in 0..<8 {
            inverse8(block + row &* 8, 1, low: 4, high: 4, shift: 3)
        }
        for column in 0..<8 {
            inverse8(block + column, 8, low: 64, high: 65, shift: 7)
        }
    }

    /// The 4-point inverse of `x` at `stride` apart (Figure 158's matrix, transposed), in place,
    /// rounded as `(y + round) >> shift`.
    @inline(__always)
    private static func inverse4(
        _ x: UnsafeMutablePointer<Int32>,
        _ stride: Int,
        round: Int32,
        shift: Int32
    ) {
        let x0 = x[0], x1 = x[stride], x2 = x[2 &* stride], x3 = x[3 &* stride]
        let even0 = 17 &* (x0 &+ x2), even1 = 17 &* (x0 &- x2)
        let odd0 = 22 &* x1 &+ 10 &* x3, odd1 = 10 &* x1 &- 22 &* x3
        x[0] = (even0 &+ odd0 &+ round) &>> shift
        x[stride] = (even1 &+ odd1 &+ round) &>> shift
        x[2 &* stride] = (even1 &- odd1 &+ round) &>> shift
        x[3 &* stride] = (even0 &- odd0 &+ round) &>> shift
    }

    /// Adds residuals `width` × `height` in `block` (row × 8 + column) to `target`, clamped to 0…255.
    @inline(__always)
    private static func add(
        _ block: UnsafeMutablePointer<Int32>,
        width: Int,
        height: Int,
        to target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        for row in 0..<height {
            let line = target + row &* stride, source = block + row &* 8
            for column in 0..<width {
                line[column] = UInt8(
                    truncatingIfNeeded: min(max(Int32(line[column]) &+ source[column], 0), 255)
                )
            }
        }
    }

    /// An inter block's 8×8 coefficients, transformed and added to `target` (§8.3.6.2).
    static func add8x8(
        _ block: UnsafeMutablePointer<Int32>,
        to target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        inverse8x8(block)
        add(block, width: 8, height: 8, to: target, stride: stride)
    }

    /// Eight wide and four high: each row by the 8-point inverse, `(y + 4) >> 3`, then each column
    /// by the 4-point one, `(y + 64) >> 7`.
    static func add8x4(
        _ block: UnsafeMutablePointer<Int32>,
        to target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        for row in 0..<4 {
            inverse8(block + row &* 8, 1, low: 4, high: 4, shift: 3)
        }
        for column in 0..<8 {
            inverse4(block + column, 8, round: 64, shift: 7)
        }
        add(block, width: 8, height: 4, to: target, stride: stride)
    }

    /// Four wide and eight high: each row by the 4-point inverse, `(y + 4) >> 3`, then each column
    /// by the 8-point one, `(y + 64) >> 7` with 1 more in the last four.
    static func add4x8(
        _ block: UnsafeMutablePointer<Int32>,
        to target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        for row in 0..<8 {
            inverse4(block + row &* 8, 1, round: 4, shift: 3)
        }
        for column in 0..<4 {
            inverse8(block + column, 8, low: 64, high: 65, shift: 7)
        }
        add(block, width: 4, height: 8, to: target, stride: stride)
    }

    /// Four by four: the 4-point inverse both ways, `(y + 4) >> 3` and `(y + 64) >> 7`.
    static func add4x4(
        _ block: UnsafeMutablePointer<Int32>,
        to target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        for row in 0..<4 {
            inverse4(block + row &* 8, 1, round: 4, shift: 3)
        }
        for column in 0..<4 {
            inverse4(block + column, 8, round: 64, shift: 7)
        }
        add(block, width: 4, height: 4, to: target, stride: stride)
    }
}
