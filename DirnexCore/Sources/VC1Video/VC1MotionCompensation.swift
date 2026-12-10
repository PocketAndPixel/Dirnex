// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Motion compensation); nothing here is FFmpeg's.

/// A block's prediction from the reference picture (ST 421 §8.3.6.5): bicubic or bilinear luma at a
/// quarter or half sample, bilinear chroma at a quarter.
enum VC1MotionCompensation {
    /// A plane of the reference picture, `width` × `height` samples, macroblock-aligned. A sample
    /// outside it is the nearest edge sample (§8.3.2).
    struct Plane {
        let samples: UnsafeMutablePointer<UInt8>
        let stride: Int
        let width: Int
        let height: Int
    }

    /// The samples a block of `size` reads from `(x, y)`, `margin` before and `margin + 1` after it
    /// each way (`margin` + 2 for bicubic): a pointer into the plane when they are all inside it,
    /// or into `window`, filled with the edge repeated, when not. Returns the pointer to `(x, y)` and
    /// its stride.
    @inline(__always)
    private static func source(
        _ plane: Plane,
        x: Int,
        y: Int,
        size: Int,
        window: UnsafeMutablePointer<UInt8>
    ) -> (UnsafeMutablePointer<UInt8>, Int) {
        if x >= 1, y >= 1, x &+ size &+ 2 <= plane.width, y &+ size &+ 2 <= plane.height {
            return (plane.samples + (y &* plane.stride &+ x), plane.stride)
        }
        let span = size &+ 3
        for row in 0..<span {
            let line = plane.samples + min(max(y &+ row &- 1, 0), plane.height &- 1) &* plane.stride
            let out = window + row &* span
            for column in 0..<span {
                out[column] = line[min(max(x &+ column &- 1, 0), plane.width &- 1)]
            }
        }
        return (window + (span &+ 1), span)
    }

    // swiftlint:disable function_parameter_count
    /// Luma at vector `(vx, vy)`, in quarter samples, for the `size` × `size` block at `(x, y)`:
    /// bicubic, or with `bilinear` the half-sample bilinear of §8.3.6.5.1. The place is clamped to
    /// −16 through the plane's size first, its fraction kept (Figure 61).
    static func predictLuma(
        _ plane: Plane,
        x: Int,
        y: Int,
        vector: VC1Vector,
        size: Int,
        bilinear: Bool,
        rounding: Int32,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int,
        scratch: VC1MotionScratch
    ) {
        let left = min(max(x &+ Int(vector.x &>> 2), -16), plane.width)
        let top = min(max(y &+ Int(vector.y &>> 2), -16), plane.height)
        let (from, fromStride) = source(plane, x: left, y: top, size: size, window: scratch.window)
        if bilinear {
            bilinearHalf(
                from, fromStride, target, stride, size: size,
                halfX: vector.x & 2 != 0, halfY: vector.y & 2 != 0, rounding: rounding
            )
        } else {
            bicubic(
                from, fromStride, target, stride, size: size,
                fractionX: Int(vector.x & 3), fractionY: Int(vector.y & 3), rounding: rounding,
                scratch: scratch
            )
        }
    }

    // swiftlint:enable function_parameter_count

    // swiftlint:disable function_parameter_count
    /// An 8 × 8 chroma block at chroma vector `(vx, vy)` for the block at `(x, y)`: bilinear at a
    /// quarter sample, `(Σ weight · sample + 8 − RND) >> 4`. The place is clamped to −8 through the
    /// plane's size first (Figure 62).
    static func predictChroma(
        _ plane: Plane,
        x: Int,
        y: Int,
        vector: VC1Vector,
        rounding: Int32,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int,
        window: UnsafeMutablePointer<UInt8>
    ) {
        let left = min(max(x &+ Int(vector.x &>> 2), -8), plane.width)
        let top = min(max(y &+ Int(vector.y &>> 2), -8), plane.height)
        let (from, fromStride) = source(plane, x: left, y: top, size: 8, window: window)
        let fx = vector.x & 3, fy = vector.y & 3
        let topLeft = (4 &- fx) &* (4 &- fy), topRight = fx &* (4 &- fy)
        let bottomLeft = (4 &- fx) &* fy, bottomRight = fx &* fy
        let round = 8 &- rounding
        for row in 0..<8 {
            let upper = from + row &* fromStride, lower = upper + fromStride, out = target + row &* stride
            for column in 0..<8 {
                let sum = topLeft &* Int32(upper[column]) &+ topRight &* Int32(upper[column &+ 1])
                    &+ bottomLeft &* Int32(lower[column]) &+ bottomRight &* Int32(lower[column &+ 1])
                out[column] = UInt8(truncatingIfNeeded: (sum &+ round) &>> 4)
            }
        }
    }

    // swiftlint:enable function_parameter_count

    // swiftlint:disable function_parameter_count
    /// Half-sample bilinear: `(a + b + 1 − RND) >> 1` between two samples and
    /// `(a + b + c + d + 2 − RND) >> 2` among four.
    private static func bilinearHalf(
        _ from: UnsafeMutablePointer<UInt8>,
        _ fromStride: Int,
        _ target: UnsafeMutablePointer<UInt8>,
        _ stride: Int,
        size: Int,
        halfX: Bool,
        halfY: Bool,
        rounding: Int32
    ) {
        for row in 0..<size {
            let line = from + row &* fromStride, out = target + row &* stride
            if halfX, halfY {
                let below = line + fromStride
                for column in 0..<size {
                    let sum = Int32(line[column]) &+ Int32(line[column &+ 1])
                        &+ Int32(below[column]) &+ Int32(below[column &+ 1])
                    out[column] = UInt8(truncatingIfNeeded: (sum &+ 2 &- rounding) &>> 2)
                }
            } else if halfX || halfY {
                let next = line + (halfX ? 1 : fromStride)
                for column in 0..<size {
                    let sum = Int32(line[column]) &+ Int32(next[column])
                    out[column] = UInt8(truncatingIfNeeded: (sum &+ 1 &- rounding) &>> 1)
                }
            } else {
                out.update(from: line, count: size)
            }
        }
    }

    // swiftlint:enable function_parameter_count

    /// The bicubic filter (§8.3.6.5.2) for a quarter (1), half (2) or three-quarter (3) step over
    /// the samples at −1, 0, 1 and 2 steps of `step`, unrounded.
    @inline(__always)
    private static func taps(_ at: UnsafeMutablePointer<UInt8>, _ step: Int, _ fraction: Int) -> Int32 {
        let before = Int32(at[-step]), here = Int32(at[0]), next = Int32(at[step]), after = Int32(
            at[2 &* step]
        )
        switch fraction {
        case 1: return -4 &* before &+ 53 &* here &+ 18 &* next &- 3 &* after
        case 2: return -before &+ 9 &* here &+ 9 &* next &- after
        default: return -3 &* before &+ 18 &* here &+ 53 &* next &- 4 &* after
        }
    }

    /// The same over 32-bit samples, for the second pass of a two-way filter.
    @inline(__always)
    private static func taps(_ at: UnsafeMutablePointer<Int32>, _ fraction: Int) -> Int32 {
        let before = at[-1], here = at[0], next = at[1], after = at[2]
        switch fraction {
        case 1: return -4 &* before &+ 53 &* here &+ 18 &* next &- 3 &* after
        case 2: return -before &+ 9 &* here &+ 9 &* next &- after
        default: return -3 &* before &+ 18 &* here &+ 53 &* next &- 4 &* after
        }
    }

    @inline(__always)
    private static func clamp(_ value: Int32) -> UInt8 {
        UInt8(truncatingIfNeeded: min(max(value, 0), 255))
    }

    // swiftlint:disable function_parameter_count
    /// Bicubic luma. One way: `(S + 32 − r) >> 6` for a quarter or three-quarter step and
    /// `(S + 8 − r) >> 4` for a half, r being 1 − RND vertically and RND horizontally. Both ways:
    /// vertically first, `(S + 2^(shift − 1) − 1 + RND) >> shift` unclamped, shift 1 for two halves,
    /// 5 for two quarter steps and 3 otherwise; then horizontally, `(S + 64 − RND) >> 7`.
    private static func bicubic(
        _ from: UnsafeMutablePointer<UInt8>,
        _ fromStride: Int,
        _ target: UnsafeMutablePointer<UInt8>,
        _ stride: Int,
        size: Int,
        fractionX: Int,
        fractionY: Int,
        rounding: Int32,
        scratch: VC1MotionScratch
    ) {
        if fractionX == 0, fractionY == 0 {
            for row in 0..<size {
                (target + row &* stride).update(from: from + row &* fromStride, count: size)
            }
            return
        }
        if fractionX != 0, fractionY != 0 {
            let shiftX: Int32 = fractionX == 2 ? 1 : 5, shiftY: Int32 = fractionY == 2 ? 1 : 5
            let shift = (shiftX &+ shiftY) &>> 1
            let round = (1 &<< (shift &- 1)) &+ rounding &- 1
            let span = size &+ 3, middle = scratch.filtered
            for row in 0..<size {
                let line = from + (row &* fromStride &- 1), out = middle + row &* span
                for column in 0..<span {
                    out[column] = (taps(line + column, fromStride, fractionY) &+ round) &>> shift
                }
            }
            let second = 64 &- rounding
            for row in 0..<size {
                let line = middle + (row &* span &+ 1), out = target + row &* stride
                for column in 0..<size {
                    out[column] = clamp((taps(line + column, fractionX) &+ second) &>> 7)
                }
            }
            return
        }
        let vertical = fractionY != 0
        let fraction = vertical ? fractionY : fractionX, step = vertical ? fromStride : 1
        let rFactor = vertical ? 1 &- rounding : rounding
        let (round, shift): (Int32, Int32) = fraction == 2 ? (8 &- rFactor, 4) : (32 &- rFactor, 6)
        for row in 0..<size {
            let line = from + row &* fromStride, out = target + row &* stride
            for column in 0..<size {
                out[column] = clamp((taps(line + column, step, fraction) &+ round) &>> shift)
            }
        }
    }
    // swiftlint:enable function_parameter_count
}

/// A motion vector, in quarter samples.
struct VC1Vector: Equatable {
    var x: Int32
    var y: Int32

    static let zero = VC1Vector(x: 0, y: 0)
}

/// Memory motion compensation works in, allocated once: a window of edge samples, 19 × 19 at most,
/// and a bicubic first pass, 16 rows of 19.
struct VC1MotionScratch {
    let window: UnsafeMutablePointer<UInt8>
    let filtered: UnsafeMutablePointer<Int32>
}
