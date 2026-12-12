// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The vector difference, ▸ Motion vectors and
// ▸ Chroma vectors); nothing here is FFmpeg's.

/// MVDATA or BLKMVDATA read (§8.3.5.2.1): the difference, in the picture's own unit, whether the
/// macroblock or block is intra, and whether coefficients follow.
struct VC1VectorDifference {
    var x: Int32
    var y: Int32
    var intra: Bool
    var more: Bool

    static let zero = VC1VectorDifference(x: 0, y: 0, intra: false, more: false)
}

extension VC1PredictedPicture {
    /// MVDATA (Figure 50), or nil for bits no code holds.
    mutating func readDifference(_ reader: inout VC1BitReader) -> VC1VectorDifference? {
        let symbol = vectorCode.read(&reader)
        guard symbol >= 0 else { return nil }
        var index = symbol + 1
        let more = index > 36
        if more { index -= 37 }
        switch index {
        case 0:
            return VC1VectorDifference(x: 0, y: 0, intra: false, more: more)
        case 35:
            // The escape: each component whole, in k bits, or one fewer in half samples.
            let fewer = inter.quarterSample ? 0 : 1
            let x = reader.read(inter.kx - fewer), y = reader.read(inter.ky - fewer)
            return VC1VectorDifference(x: Int32(x), y: Int32(y), intra: false, more: more)
        case 36:
            return VC1VectorDifference(x: 0, y: 0, intra: true, more: more)
        default:
            let x = readComponent(&reader, sizeClass: index % 6)
            let y = readComponent(&reader, sizeClass: index / 6)
            return VC1VectorDifference(x: x, y: y, intra: false, more: more)
        }
    }

    /// One component of a difference in size class 0 to 5: its bits, the lowest the sign and the
    /// rest added to the class's offset.
    private func readComponent(_ reader: inout VC1BitReader, sizeClass: Int) -> Int32 {
        guard sizeClass > 0 else { return 0 }
        let sizes = [0, 2, 3, 4, 5, 8], offsets: [Int32] = [0, 1, 3, 7, 15, 31]
        let size = sizes[sizeClass] - (sizeClass == 5 && !inter.quarterSample ? 1 : 0)
        let bits = Int32(reader.read(size))
        let size1 = (bits >> 1) + offsets[sizeClass]
        return bits & 1 == 1 ? -size1 : size1
    }

    /// The vector at luma block `index`.
    private func vector(at index: Int) -> VC1Vector {
        VC1Vector(x: buffers.vectors[2 * index], y: buffers.vectors[2 * index + 1])
    }

    /// Stores `vector` for the luma blocks in `blocks`.
    func storeVector(_ vector: VC1Vector, _ place: VC1MacroblockPlace, blocks: Range<Int>) {
        for block in blocks {
            buffers.vectors[2 * place.luma(block)] = vector.x
            buffers.vectors[2 * place.luma(block) + 1] = vector.y
        }
    }

    /// Keeps `vector` as the one a B-picture's direct mode takes for the macroblock (§8.4.5.4), pulled
    /// back first by Figure 68: its whole samples plus 8 × the macroblock's column, or row, moved to
    /// within −8 and 8 × the macroblocks across, or down, its fraction kept.
    func bufferDirect(_ vector: VC1Vector, _ place: VC1MacroblockPlace) {
        buffers.direct[2 * place.index] = VC1BidirectionalPicture.pullBuffered(
            vector.x,
            at: place.column,
            count: buffers.columns
        )
        buffers.direct[2 * place.index + 1] = VC1BidirectionalPicture.pullBuffered(
            vector.y,
            at: place.row,
            count: buffers.rows
        )
    }

    /// The vector of an inter macroblock (block 0 with `oneVector`) or luma block (§8.3.5.3): the
    /// prediction from the neighbours, pulled back toward the picture, chosen again by HYBRIDPRED
    /// when it asks, plus `difference`, wrapped into the vector range.
    mutating func predictVector(
        _ reader: inout VC1BitReader,
        _ place: VC1MacroblockPlace,
        block: Int,
        oneVector: Bool,
        _ difference: VC1VectorDifference
    ) -> VC1Vector {
        let here = place.luma(block), stride = place.lumaStride
        let last = place.column == buffers.columns - 1
        let aValid = place.row > 0 || block >= 2
        let cValid = place.column > 0 || block & 1 == 1
        let bValid = aValid && (!oneVector || buffers.columns > 1)
        // B (Figures 52 and 53): above and to the right, or to the left where there is no right.
        let offset = switch (oneVector, block) {
        case (true, _): last ? -1 : 2
        case (false, 0): place.column > 0 ? -1 : 1
        case (false, 1): last ? -1 : 1
        case (false, 2): 1
        default: -1
        }
        let vectorA = aValid ? vector(at: here - stride) : .zero
        let vectorB = bValid ? vector(at: here - stride + offset) : .zero
        let vectorC = cValid ? vector(at: here - 1) : .zero
        var predicted: VC1Vector
        if (aValid ? 1 : 0) + (bValid ? 1 : 0) + (cValid ? 1 : 0) > 1 {
            predicted = VC1Vector(
                x: median(vectorA.x, vectorB.x, vectorC.x),
                y: median(vectorA.y, vectorB.y, vectorC.y)
            )
        } else {
            predicted = aValid ? vectorA : cValid ? vectorC : vectorB
        }
        pullBack(&predicted, place, block: block, oneVector: oneVector)
        // HYBRIDPRED (§8.3.5.3.5): only with A and C both there, and the prediction far from one.
        if aValid, cValid {
            let fromA = abs(predicted.x - vectorA.x) + abs(predicted.y - vectorA.y)
            let fromC = abs(predicted.x - vectorC.x) + abs(predicted.y - vectorC.y)
            if fromA > 32 || fromC > 32 { predicted = reader.readBit() ? vectorA : vectorC }
        }
        let scale: Int32 = inter.quarterSample ? 1 : 2
        let rangeX = Int32(inter.rangeX), rangeY = Int32(inter.rangeY)
        return VC1Vector(
            x: (predicted.x &+ difference.x &* scale &+ rangeX) & (2 &* rangeX &- 1) &- rangeX,
            y: (predicted.y &+ difference.y &* scale &+ rangeY) & (2 &* rangeY &- 1) &- rangeY
        )
    }

    /// §8.3.5.3.4: a prediction that would put the macroblock (floor −60) or block (−28) wholly
    /// outside the picture is moved to its edge.
    private func pullBack(
        _ vector: inout VC1Vector,
        _ place: VC1MacroblockPlace,
        block: Int,
        oneVector: Bool
    ) {
        let floor: Int32 = oneVector ? -60 : -28
        let x = Int32(place.column * 64 + (block & 1) * 32), y = Int32(
            place.row * 64 + (block >> 1) * 32
        )
        let right = Int32(buffers.columns * 64 - 4), bottom = Int32(buffers.rows * 64 - 4)
        if x + vector.x < floor {
            vector.x = floor - x
        } else if x + vector.x > right {
            vector.x = right - x
        }
        if y + vector.y < floor {
            vector.y = floor - y
        } else if y + vector.y > bottom {
            vector.y = bottom - y
        }
    }

    private func median(_ first: Int32, _ second: Int32, _ third: Int32) -> Int32 {
        max(min(first, second), min(max(first, second), third))
    }

    /// The luma vector a four-vector macroblock's chroma vector is made from (§8.3.5.4.2), from its
    /// inter blocks (`intra` has a bit for each intra one): with four, the middle two summed and
    /// halved; with three, their median; with two, the two summed and halved. Halved toward 0.
    func chromaSource(_ place: VC1MacroblockPlace, intra: Int) -> VC1Vector {
        withUnsafeTemporaryAllocation(of: Int32.self, capacity: 8) { values in
            var count = 0
            for block in 0..<4 where intra >> block & 1 == 0 {
                values[count] = buffers.vectors[2 * place.luma(block)]
                values[4 + count] = buffers.vectors[2 * place.luma(block) + 1]
                count += 1
            }
            func combine(_ at: Int) -> Int32 {
                let first = values[at], second = values[at + 1]
                switch count {
                case 4:
                    let third = values[at + 2], fourth = values[at + 3]
                    let sum = first + second + third + fourth
                    let low = min(min(first, second), min(third, fourth))
                    let high = max(max(first, second), max(third, fourth))
                    return (sum - low - high) / 2
                case 3: return median(first, second, values[at + 2])
                default: return (first + second) / 2
                }
            }
            return VC1Vector(x: combine(0), y: combine(4))
        }
    }

    /// Predicts the 16 × 16 luma of the macroblock, or 8 × 8 of luma block `block`, at `vector`.
    func compensateLuma(_ place: VC1MacroblockPlace, block: Int?, vector: VC1Vector) {
        let part = block ?? 0
        let x = place.column * 16 + (part & 1) * 8, y = place.row * 16 + (part >> 1) * 8
        VC1MotionCompensation.predictLuma(
            lumaPlane, x: x, y: y, vector: vector, size: block == nil ? 16 : 8,
            bilinear: inter.mode == .halfSampleBilinear, rounding: rounding,
            into: frame.luma + y * buffers.lumaStride + x, stride: buffers.lumaStride,
            scratch: buffers.motion
        )
    }

    /// Predicts both chroma blocks from luma vector `vector` (§8.3.5.4.2): halved, a quarter sample of
    /// 3 rounded up, kept for the loop filter, then moved off a quarter sample under FASTUVMC.
    func compensateChroma(_ place: VC1MacroblockPlace, vector: VC1Vector) {
        func halve(_ value: Int32) -> Int32 {
            (value + (value & 3 == 3 ? 1 : 0)) >> 1
        }
        var chroma = VC1Vector(x: halve(vector.x), y: halve(vector.y))
        buffers.chromaVectors[2 * place.index] = chroma.x
        buffers.chromaVectors[2 * place.index + 1] = chroma.y
        if fastChroma {
            chroma.x += chroma.x < 0 ? chroma.x & 1 : -(chroma.x & 1)
            chroma.y += chroma.y < 0 ? chroma.y & 1 : -(chroma.y & 1)
        }
        let x = place.column * 8, y = place.row * 8, stride = buffers.chromaStride
        VC1MotionCompensation.predictChroma(
            cbPlane, x: x, y: y, vector: chroma, rounding: rounding,
            into: frame.cb + y * stride + x, stride: stride, window: buffers.motion.window
        )
        VC1MotionCompensation.predictChroma(
            crPlane, x: x, y: y, vector: chroma, rounding: rounding,
            into: frame.cr + y * stride + x, stride: stride, window: buffers.motion.window
        )
    }
}
