// Written from docs/MPEG4-VIDEO.md ▸ Quarter-pel ▸ The macroblock, ▸ Interlacing ▸ Field prediction
// and ▸ Quarter-pel and interlacing together, which describe FFmpeg's decoder in our own words.
// Nothing here is translated from FFmpeg's code. Its half-pel frame case is MBMotionComp's, which
// this target ports from Android's decoder (PictureDecoder+Motion.swift).

/// One direction's vectors for a macroblock, in half or quarter samples as the layer says.
struct MacroblockMotion {
    enum Shape {
        /// One vector for the whole macroblock, at index 0.
        case whole
        /// One for each 8 × 8 luma block, in block order.
        case quarters
        /// One for each field, the top's at index 0 and the bottom's at 1, each reading the field of
        /// the reference that `references` names.
        case fields
    }

    var shape = Shape.whole
    var x = SIMD4<Int>()
    var y = SIMD4<Int>()
    /// For `fields`: the reference field the top and the bottom field read, 0 top, 1 bottom.
    var references = SIMD2<Int>(0, 1)
}

extension PictureDecoder {
    /// Predicts the macroblock from `frame` along `motion` into a buffer laid out as `prediction`:
    /// the luma 16 × 16, then Cb and Cr side by side below it, 8 × 8 each, all 16 to a row.
    func predict(
        from frame: Frame,
        _ motion: MacroblockMotion,
        roundingType: Int,
        into target: UnsafeMutablePointer<UInt8>
    ) {
        let left = column << 4
        let top = row << 4
        let rounding = 1 &- roundingType
        switch motion.shape {
        case .whole where quarterPel:
            QuarterPel.predict(
                frame.luma, width: width, height: height,
                x: (left << 2) &+ motion.x[0], y: (top << 2) &+ motion.y[0],
                size: 16, roundingType: roundingType, into: target, stride: 16
            )
            let chromaX = Self.chromaVector(motion.x[0] / 2)
            let chromaY = Self.chromaVector(motion.y[0] / 2)
            predictChroma(
                frame,
                x: left &+ chromaX,
                y: top &+ chromaY,
                rounding: rounding,
                into: target
            )
        case .whole, .quarters:
            var sumX = 0, sumY = 0
            for block in 0..<4 {
                let index = motion.shape == .whole ? 0 : block
                let vectorX = motion.x[index], vectorY = motion.y[index]
                let blockLeft = left &+ (block & 1) &* 8
                let blockTop = top &+ (block >> 1) &* 8
                let out = target + ((block >> 1) &* 128 &+ (block & 1) &* 8)
                if quarterPel {
                    QuarterPel.predict(
                        frame.luma, width: width, height: height,
                        x: (blockLeft << 2) &+ vectorX, y: (blockTop << 2) &+ vectorY,
                        size: 8, roundingType: roundingType, into: out, stride: 16
                    )
                    sumX &+= vectorX / 2
                    sumY &+= vectorY / 2
                } else {
                    Self.predictBlock(
                        frame.luma, width: width, height: height,
                        x: (blockLeft << 1) &+ vectorX, y: (blockTop << 1) &+ vectorY,
                        rounding: rounding, into: out, stride: 16
                    )
                    sumX &+= vectorX
                    sumY &+= vectorY
                }
            }
            let whole = motion.shape == .whole
            let chromaX = whole ? Self.chromaVector(motion.x[0]) : Self.chromaVector(sum: sumX)
            let chromaY = whole ? Self.chromaVector(motion.y[0]) : Self.chromaVector(sum: sumY)
            predictChroma(
                frame,
                x: left &+ chromaX,
                y: top &+ chromaY,
                rounding: rounding,
                into: target
            )
        case .fields:
            for field in 0..<2 {
                predictField(
                    field, from: frame, motion,
                    roundingType: roundingType, into: target + field &* 16
                )
            }
        }
    }

    /// One field of the macroblock, a 16 × 8 block of the field's rows, from the reference field
    /// `motion` names, into every other row of the prediction buffer starting at `target`.
    private func predictField(
        _ field: Int,
        from frame: Frame,
        _ motion: MacroblockMotion,
        roundingType: Int,
        into target: UnsafeMutablePointer<UInt8>
    ) {
        let left = column << 4
        let fieldTop = row << 3
        let reference = motion.references[field]
        let vectorX = motion.x[field], vectorY = motion.y[field]
        let rounding = 1 &- roundingType
        for half in 0..<2 {
            let blockLeft = left &+ half &* 8
            if quarterPel {
                QuarterPel.predict(
                    frame.luma, width: width, height: height, field: reference,
                    x: (blockLeft << 2) &+ vectorX, y: (fieldTop << 2) &+ vectorY,
                    size: 8, roundingType: roundingType, into: target + half &* 8, stride: 32
                )
            } else {
                Self.predictBlock(
                    frame.luma, width: width, height: height, field: reference,
                    x: (blockLeft << 1) &+ vectorX, y: (fieldTop << 1) &+ vectorY,
                    rounding: rounding, into: target + half &* 8, stride: 32
                )
            }
        }
        let chromaX = Self.chromaVector(quarterPel ? vectorX / 2 : vectorX)
        let chromaY = Self.chromaVector(quarterPel ? vectorY >> 1 : vectorY)
        for plane in 0..<2 {
            Self.predictBlock(
                plane == 0 ? frame.cb : frame.cr, width: width >> 1, height: height >> 1,
                field: reference, x: left &+ chromaX, y: fieldTop &+ chromaY, rows: 4,
                rounding: rounding, into: target + (256 &+ plane &* 8), stride: 32
            )
        }
    }

    /// Both 8 × 8 chroma blocks at `(x, y)` in chroma half-pels.
    private func predictChroma(
        _ frame: Frame,
        x: Int,
        y: Int,
        rounding: Int,
        into target: UnsafeMutablePointer<UInt8>
    ) {
        for plane in 0..<2 {
            Self.predictBlock(
                plane == 0 ? frame.cb : frame.cr, width: width >> 1, height: height >> 1,
                x: x, y: y, rounding: rounding, into: target + (256 &+ plane &* 8), stride: 16
            )
        }
    }

    /// Adds each coded block's residual to the prediction in the picture, and copies the prediction
    /// of the others. With field DCT the luma blocks take the field rows of both. False on a code
    /// error.
    mutating func addResidual(_ codedBlocks: Int) -> Bool {
        let prediction = buffers.prediction
        for component in 0..<6 {
            let (target, stride) = destination(component)
            let (offset, sourceStride) = predictionPlace(component)
            let source = prediction + offset
            if (codedBlocks >> (5 &- component)) & 1 != 0 {
                guard decodeInterBlock(component) else { return false }
                InverseTransform.add(
                    buffers.blocks + component &* 64, buffers.transform,
                    prediction: source, predictionStride: sourceStride,
                    into: target, stride: stride
                )
            } else {
                for line in 0..<8 {
                    (target + line &* stride).update(from: source + line &* sourceStride, count: 8)
                }
            }
        }
        return true
    }

    /// Where a block lies in the prediction buffer, and that buffer's stride for it: a field block
    /// (`dct_type` 1) is every other row.
    func predictionPlace(_ component: Int) -> (offset: Int, stride: Int) {
        if component >= 4 { return (256 &+ (component &- 4) &* 8, 16) }
        if fieldTransform { return ((component >> 1) &* 16 &+ (component & 1) &* 8, 32) }
        return ((component >> 1) &* 128 &+ (component & 1) &* 8, 16)
    }
}
