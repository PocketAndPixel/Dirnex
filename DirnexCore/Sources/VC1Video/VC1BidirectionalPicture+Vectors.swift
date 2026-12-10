// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ B-pictures); nothing here is FFmpeg's.

extension VC1BidirectionalPicture {
    /// Figure 69: the vector buffered from the backward anchor, scaled by the fraction toward each
    /// anchor, in quarter samples or, in the half-sample mode, rounded to half samples, then pulled
    /// back to put the macroblock no further out than 15 samples past the picture.
    func directVectors(_ place: VC1MacroblockPlace) -> (forward: VC1Vector, backward: VC1Vector) {
        let buffers = picture.buffers, quarter = picture.inter.quarterSample
        let buffered = VC1Vector(
            x: buffers.direct[2 * place.index],
            y: buffers.direct[2 * place.index + 1]
        )
        func vector(_ factor: Int32) -> VC1Vector {
            VC1Vector(
                x: Self.pullDirect(
                    Self.scaleDirect(buffered.x, factor: factor, quarter: quarter),
                    at: place.column, count: buffers.columns
                ),
                y: Self.pullDirect(
                    Self.scaleDirect(buffered.y, factor: factor, quarter: quarter),
                    at: place.row, count: buffers.rows
                )
            )
        }
        return (vector(scaleFactor), vector(scaleFactor &- 256))
    }

    /// §8.4.5.7: a 1-MV P-picture's prediction (§8.3.5.3.1) from forward context 0 or backward context
    /// 1, with no HYBRIDPRED, pulled back as §8.4.5.8 does in the main profile: in half the
    /// macroblock's quarter samples, to −28 through 32 × the macroblocks across, or down, less 4.
    func predict(_ place: VC1MacroblockPlace, context: Int) -> VC1Vector {
        let buffers = picture.buffers, columns = buffers.columns
        func vector(at index: Int) -> VC1Vector {
            VC1Vector(
                x: buffers.contexts[4 * index + 2 * context],
                y: buffers.contexts[4 * index + 2 * context + 1]
            )
        }
        let aValid = place.row > 0, cValid = place.column > 0, bValid = aValid && columns > 1
        let offset = place.column == columns - 1 ? -1 : 1
        let vectorA = aValid ? vector(at: place.index - columns) : .zero
        let vectorB = bValid ? vector(at: place.index - columns + offset) : .zero
        let vectorC = cValid ? vector(at: place.index - 1) : .zero
        var predicted: VC1Vector
        if (aValid ? 1 : 0) + (bValid ? 1 : 0) + (cValid ? 1 : 0) > 1 {
            predicted = VC1Vector(
                x: median(vectorA.x, vectorB.x, vectorC.x),
                y: median(vectorA.y, vectorB.y, vectorC.y)
            )
        } else {
            predicted = aValid ? vectorA : cValid ? vectorC : vectorB
        }
        return VC1Vector(
            x: Self.pullPredicted(predicted.x, at: place.column, count: columns),
            y: Self.pullPredicted(predicted.y, at: place.row, count: buffers.rows)
        )
    }

    private func median(_ first: Int32, _ second: Int32, _ third: Int32) -> Int32 {
        max(min(first, second), min(max(first, second), third))
    }

    /// The prediction plus the difference, in the picture's unit, wrapped into the vector range.
    func add(_ predicted: VC1Vector, _ difference: VC1VectorDifference) -> VC1Vector {
        let inter = picture.inter, scale: Int32 = inter.quarterSample ? 1 : 2
        let rangeX = Int32(inter.rangeX), rangeY = Int32(inter.rangeY)
        return VC1Vector(
            x: (predicted.x &+ difference.x &* scale &+ rangeX) & (2 &* rangeX &- 1) &- rangeX,
            y: (predicted.y &+ difference.y &* scale &+ rangeY) & (2 &* rangeY &- 1) &- rangeY
        )
    }

    /// Fills the macroblock's place in both contexts (§8.4.5.6.1).
    func store(_ place: VC1MacroblockPlace, forward: VC1Vector, backward: VC1Vector) {
        let contexts = picture.buffers.contexts + 4 * place.index
        contexts[0] = forward.x
        contexts[1] = forward.y
        contexts[2] = backward.x
        contexts[3] = backward.y
    }

    /// Predicts the macroblock from the forward anchor at `forward`, the backward at `backward`, or,
    /// where both are given, the two averaged and rounded up (§8.4.5.3).
    func compensate(_ place: VC1MacroblockPlace, forward: VC1Vector?, backward: VC1Vector?) {
        let buffers = picture.buffers, frame = picture.frame
        let lumaStride = buffers.lumaStride, chromaStride = buffers.chromaStride
        let x = place.column * 16, y = place.row * 16
        let chromaOffset = y / 2 * chromaStride + x / 2
        let target = VC1MotionTarget(
            luma: frame.luma + y * lumaStride + x, cb: frame.cb + chromaOffset,
            cr: frame.cr + chromaOffset, lumaStride: lumaStride, chromaStride: chromaStride
        )
        if let forward { predict(place, forward, from: self.forward, into: target) }
        guard let backward else { return }
        guard forward != nil else {
            predict(place, backward, from: self.backward, into: target)
            return
        }
        let second = VC1MotionTarget(
            luma: buffers.average, cb: buffers.average + 256, cr: buffers.average + 320,
            lumaStride: 16, chromaStride: 8
        )
        predict(place, backward, from: self.backward, into: second)
        target.average(second)
    }

    /// One anchor's prediction at `vector` pulled back by Figure 73, so the macroblock starts no further
    /// out than 16 samples past the picture, its fraction kept; chroma from the vector as pulled back
    /// (Figure 72), with no pullback of its own.
    private func predict(
        _ place: VC1MacroblockPlace,
        _ vector: VC1Vector,
        from anchor: VC1Anchor,
        into target: VC1MotionTarget
    ) {
        let buffers = picture.buffers
        let x = place.column * 16, y = place.row * 16
        let luma = VC1Vector(
            x: Self.pullCompensated(vector.x, at: place.column, count: buffers.columns),
            y: Self.pullCompensated(vector.y, at: place.row, count: buffers.rows)
        )
        VC1MotionCompensation.predictLuma(
            anchor.luma, x: x, y: y, vector: luma, size: 16,
            bilinear: picture.inter.mode == .halfSampleBilinear, rounding: picture.rounding,
            into: target.luma, stride: target.lumaStride, scratch: buffers.motion
        )
        let chroma = VC1BidirectionalPicture.chromaVector(luma, fast: picture.fastChroma)
        for (plane, samples) in [(anchor.cb, target.cb), (anchor.cr, target.cr)] {
            VC1MotionCompensation.predictChroma(
                plane, x: x / 2, y: y / 2, vector: chroma, rounding: picture.rounding,
                into: samples, stride: target.chromaStride, window: buffers.motion.window
            )
        }
    }

    /// Figure 72: the luma vector halved, a quarter sample of 3 rounded up, then under FASTUVMC an odd
    /// quarter moved toward 0.
    static func chromaVector(_ luma: VC1Vector, fast: Bool) -> VC1Vector {
        func halve(_ value: Int32) -> Int32 {
            let half = (value + (value & 3 == 3 ? 1 : 0)) >> 1
            guard fast, half & 1 != 0 else { return half }
            return half > 0 ? half - 1 : half + 1
        }
        return VC1Vector(x: halve(luma.x), y: halve(luma.y))
    }
}

/// The B-picture's rules for one component of a vector in quarter samples, given its macroblock's
/// column or row (`at`) and the macroblocks across or down (`count`).
extension VC1BidirectionalPicture {
    /// Figure 68, for a vector an anchor P-picture buffers: its whole samples added to 8 × `at` are
    /// kept within −8 and 8 × `count`, its fraction left as it was.
    static func pullBuffered(_ value: Int32, at: Int, count: Int) -> Int32 {
        let whole = Int32(at << 3) &+ (value >> 2), limit = Int32(count << 3)
        if whole < -8 { return value &- (whole &+ 8) &* 4 }
        if whole > limit { return value &- (whole &- limit) &* 4 }
        return value
    }

    /// Figure 69's scaling of a buffered component by ScaleFactor, or ScaleFactor − 256 toward the
    /// backward anchor: rounded to quarter samples, or to half samples in the half-sample mode.
    static func scaleDirect(_ value: Int32, factor: Int32, quarter: Bool) -> Int32 {
        quarter ? (value &* factor &+ 128) >> 8 : 2 &* ((value &* factor &+ 255) >> 9)
    }

    /// Figure 69's pullback: the macroblock moved to within 15 samples left of or above the picture and
    /// 15 past its macroblocks' last.
    static func pullDirect(_ value: Int32, at: Int, count: Int) -> Int32 {
        let origin = Int32(at * 64)
        return min(max(origin &+ value, -60), Int32(count * 64 - 4)) &- origin
    }

    /// §8.4.5.8's main-profile pullback of a predicted vector, in half the quarter samples: −28 through
    /// 32 × `count` − 4, less 32 × `at`.
    static func pullPredicted(_ value: Int32, at: Int, count: Int) -> Int32 {
        let origin = Int32(at * 32)
        return min(max(origin &+ value, -28), Int32(count * 32 - 4)) &- origin
    }

    /// Figure 73, before motion compensation: the whole samples added to 16 × `at` are kept within −16
    /// and 16 × `count`, the fraction left as it was.
    static func pullCompensated(_ value: Int32, at: Int, count: Int) -> Int32 {
        let origin = at * 16, position = origin &+ Int(value >> 2)
        if position < -16 { return Int32((-16 - origin) << 2) | value & 3 }
        if position > count * 16 { return Int32((count * 16 - origin) << 2) | value & 3 }
        return value
    }
}

/// Where a macroblock's prediction goes: a 16 × 16 luma block and two 8 × 8 chroma blocks.
struct VC1MotionTarget {
    let luma: UnsafeMutablePointer<UInt8>
    let cb: UnsafeMutablePointer<UInt8>
    let cr: UnsafeMutablePointer<UInt8>
    let lumaStride: Int
    let chromaStride: Int

    /// Each sample averaged with `other`'s, rounded up.
    func average(_ other: VC1MotionTarget) {
        func blend(
            _ into: UnsafeMutablePointer<UInt8>,
            _ stride: Int,
            _ from: UnsafeMutablePointer<UInt8>,
            _ fromStride: Int,
            _ size: Int
        ) {
            for row in 0..<size {
                let line = into + row * stride, source = from + row * fromStride
                for column in 0..<size {
                    line[column] = UInt8((UInt16(line[column]) + UInt16(source[column]) + 1) >> 1)
                }
            }
        }
        blend(luma, lumaStride, other.luma, other.lumaStride, 16)
        blend(cb, chromaStride, other.cb, other.chromaStride, 8)
        blend(cr, chromaStride, other.cr, other.chromaStride, 8)
    }
}
