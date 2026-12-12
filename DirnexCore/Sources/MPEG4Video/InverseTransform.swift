/// The 8×8 inverse DCT, and writing its result into a picture.
///
/// The decoder's own: a separable transform in integers, even and odd halves per pass, with the
/// cosines scaled by 2^13. It meets IEEE 1180's accuracy in all six of its runs (PLAN.md §M43 ▸
/// P0), which is what MPEG-4 asks of a decoder's IDCT. Android's decoder has a variable-complexity
/// one of its own, which this replaces.
package enum InverseTransform {
    /// Transforms `block` into `output`, rows then columns. A row of zeros stays zeros.
    @inline(__always)
    static func transform(_ block: UnsafePointer<Int16>, into output: UnsafeMutablePointer<Int32>) {
        var row = 0
        while row < 8 {
            let input = block + row &* 8
            let out = output + row &* 8
            if input[1] == 0, input[2] == 0, input[3] == 0, input[4] == 0, input[5] == 0,
               input[6] == 0, input[7] == 0 {
                let value = Int32(truncatingIfNeeded: (Int(input[0]) &* 5793 &+ 1024) >> 11)
                out.update(repeating: value, count: 8)
            } else {
                butterfly(
                    Int(input[0]), Int(input[1]), Int(input[2]), Int(input[3]),
                    Int(input[4]), Int(input[5]), Int(input[6]), Int(input[7]),
                    into: out, stride: 1, shift: 11
                )
            }
            row &+= 1
        }
        var column = 0
        while column < 8 {
            let at = output + column
            butterfly(
                Int(at[0]), Int(at[8]), Int(at[16]), Int(at[24]),
                Int(at[32]), Int(at[40]), Int(at[48]), Int(at[56]),
                into: at, stride: 8, shift: 17
            )
            column &+= 1
        }
    }

    @inline(__always)
    // swiftlint:disable:next function_parameter_count
    private static func butterfly(
        _ x0: Int, _ x1: Int, _ x2: Int, _ x3: Int,
        _ x4: Int, _ x5: Int, _ x6: Int, _ x7: Int,
        into out: UnsafeMutablePointer<Int32>,
        stride: Int,
        shift: Int
    ) {
        let c1 = 8035, c2 = 7568, c3 = 6811, c4 = 5793, c5 = 4551, c6 = 3135, c7 = 1598
        let a0 = (x0 &+ x4) &* c4, a1 = (x0 &- x4) &* c4
        let a2 = x2 &* c6 &- x6 &* c2, a3 = x2 &* c2 &+ x6 &* c6
        let e0 = a0 &+ a3, e1 = a1 &+ a2, e2 = a1 &- a2, e3 = a0 &- a3
        let o0 = x1 &* c1 &+ x3 &* c3 &+ x5 &* c5 &+ x7 &* c7
        let o1 = x1 &* c3 &- x3 &* c7 &- x5 &* c1 &- x7 &* c5
        let o2 = x1 &* c5 &- x3 &* c1 &+ x5 &* c7 &+ x7 &* c3
        let o3 = x1 &* c7 &- x3 &* c5 &+ x5 &* c3 &- x7 &* c1
        let round = 1 << (shift &- 1)
        out[0] = Int32(truncatingIfNeeded: (e0 &+ o0 &+ round) >> shift)
        out[7 &* stride] = Int32(truncatingIfNeeded: (e0 &- o0 &+ round) >> shift)
        out[stride] = Int32(truncatingIfNeeded: (e1 &+ o1 &+ round) >> shift)
        out[6 &* stride] = Int32(truncatingIfNeeded: (e1 &- o1 &+ round) >> shift)
        out[2 &* stride] = Int32(truncatingIfNeeded: (e2 &+ o2 &+ round) >> shift)
        out[5 &* stride] = Int32(truncatingIfNeeded: (e2 &- o2 &+ round) >> shift)
        out[3 &* stride] = Int32(truncatingIfNeeded: (e3 &+ o3 &+ round) >> shift)
        out[4 &* stride] = Int32(truncatingIfNeeded: (e3 &- o3 &+ round) >> shift)
    }

    /// An intra block: the transform, clamped to 0…255, written at `destination`.
    package static func put(
        _ block: UnsafePointer<Int16>,
        _ scratch: UnsafeMutablePointer<Int32>,
        into destination: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        transform(block, into: scratch)
        var row = 0
        while row < 8 {
            let source = scratch + row &* 8
            let target = destination + row &* stride
            var column = 0
            while column < 8 {
                target[column] = clamp(Int(source[column]))
                column &+= 1
            }
            row &+= 1
        }
    }

    // swiftlint:disable function_parameter_count
    /// An inter block: the transform added to the prediction, clamped, written at `destination`.
    package static func add(
        _ block: UnsafePointer<Int16>,
        _ scratch: UnsafeMutablePointer<Int32>,
        prediction: UnsafePointer<UInt8>,
        predictionStride: Int,
        into destination: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        // swiftlint:enable function_parameter_count
        transform(block, into: scratch)
        var row = 0
        while row < 8 {
            let source = scratch + row &* 8
            let predicted = prediction + row &* predictionStride
            let target = destination + row &* stride
            var column = 0
            while column < 8 {
                target[column] = clamp(Int(source[column]) &+ Int(predicted[column]))
                column &+= 1
            }
            row &+= 1
        }
    }

    @inline(__always)
    static func clamp(_ value: Int) -> UInt8 {
        UInt8(truncatingIfNeeded: value < 0 ? 0 : (value > 255 ? 255 : value))
    }
}
