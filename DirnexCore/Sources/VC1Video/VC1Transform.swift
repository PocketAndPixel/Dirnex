// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The inverse transform); nothing here is
// FFmpeg's.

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
}
