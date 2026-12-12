// Written from docs/MSMPEG4-VIDEO.md ▸ P-pictures, which describes FFmpeg's decoder in our own words.
// Nothing here is translated from FFmpeg's code.

import MPEG4Video

extension MSMPEG4PictureDecoder {
    /// Decodes a P-picture's macroblocks from `reference`, rounding between samples when `rounding` is
    /// 1. Returns the first macroblock it could not decode, or nil when all of them were.
    mutating func decodePredictedPicture(from reference: MSMPEG4Frame, rounding: Int) -> Int? {
        guard bandRows > 0 else { return 0 }
        for number in 0..<buffers.total {
            moveTo(number)
            guard decodePredictedMacroblock(number, reference: reference, rounding: rounding) else {
                return number
            }
        }
        return nil
    }

    /// ▸ P-pictures ▸ The macroblock. False when it cannot be decoded.
    private mutating func decodePredictedMacroblock(
        _ number: Int,
        reference: MSMPEG4Frame,
        rounding: Int
    ) -> Bool {
        let vector = buffers.vectors + 2 &* number
        if header.skipFlag, reader.readBit() {
            buffers.intra[number] = 0
            vector[0] = 0
            vector[1] = 0
            predict(from: reference, x: 0, y: 0, rounding: rounding)
            return !reader.isOverrun
        }
        let symbol = MSMPEG4Codes.interMacroblock.read(&reader)
        guard symbol >= 0 else { return false }
        let pattern = symbol & 0x3F
        if symbol & 0x40 == 0 {
            vector[0] = 0
            vector[1] = 0
            return decodeIntraMacroblock(pattern: pattern)
        }
        buffers.intra[number] = 0
        if header.macroblockTables, pattern != 0 { readMacroblockTable() }
        let predicted = predictVector(number)
        guard let moved = readVector(predicted) else { return false }
        vector[0] = Int16(truncatingIfNeeded: moved.x)
        vector[1] = Int16(truncatingIfNeeded: moved.y)
        predict(from: reference, x: moved.x, y: moved.y, rounding: rounding)
        let block = buffers.block
        for component in 0..<6 where (pattern >> (5 &- component)) & 1 != 0 {
            block.update(repeating: 0, count: 64)
            guard readCoefficients(chromaSet, intra: false, scan: 192) else { return false }
            let (target, stride) = destination(component)
            InverseTransform.add(
                block,
                buffers.scratch,
                prediction: target,
                predictionStride: stride,
                into: target,
                stride: stride
            )
        }
        return !reader.isOverrun
    }

    /// ▸ Vectors ▸ The prediction: from the left in a band's first row, else each component the
    /// median of the left, above and above-right, any outside the picture (0, 0).
    private func predictVector(_ number: Int) -> (x: Int, y: Int) {
        let vectors = buffers.vectors
        func component(_ macroblock: Int, _ axis: Int) -> Int {
            Int(vectors[2 &* macroblock &+ axis])
        }
        if bandTop {
            guard column > 0 else { return (0, 0) }
            return (component(number &- 1, 0), component(number &- 1, 1))
        }
        let above = number &- columns
        func median(_ axis: Int) -> Int {
            let left = column > 0 ? component(number &- 1, axis) : 0
            let up = component(above, axis)
            let right = column &+ 1 < columns ? component(above &+ 1, axis) : 0
            return max(min(left, up), min(max(left, up), right))
        }
        return (median(0), median(1))
    }

    /// ▸ Vectors ▸ The code and the vector. Nil for bits no code holds.
    private mutating func readVector(_ predicted: (x: Int, y: Int)) -> (x: Int, y: Int)? {
        let table = header.vectorTable
        let index = MSMPEG4Codes.vectors[table].read(&reader)
        guard index >= 0 else { return nil }
        var value = Int(MSMPEG4Codes.vectorValues[table][index])
        if value == 0 {
            value = reader.read(6) << 8
            value |= reader.read(6)
        }
        func wrap(_ component: Int) -> Int {
            component <= -64 ? component &+ 64 : (component >= 64 ? component &- 64 : component)
        }
        return (wrap((value >> 8) &+ predicted.x &- 32), wrap((value & 0xFF) &+ predicted.y &- 32))
    }

    /// ▸ Prediction: the macroblock's four luma and two chroma blocks from `reference`, moved by the
    /// vector `(x, y)` in half samples, written into the picture.
    private func predict(from reference: MSMPEG4Frame, x: Int, y: Int, rounding: Int) {
        let lumaStride = buffers.lumaStride, lumaHeight = buffers.rows &* 16
        for component in 0..<4 {
            let left = column &* 16 &+ (component & 1) &* 8, top = row &* 16 &+ (component >> 1) &* 8
            HalfSamplePrediction.predict(
                reference.luma,
                width: lumaStride,
                height: lumaHeight,
                x: left &* 2 &+ x,
                y: top &* 2 &+ y,
                rounding: rounding,
                into: frame.luma + (top &* lumaStride &+ left),
                stride: lumaStride
            )
        }
        let chromaX = HalfSamplePrediction.chromaVector(x)
        let chromaY = HalfSamplePrediction.chromaVector(y)
        let chromaStride = buffers.chromaStride, chromaHeight = buffers.rows &* 8
        let at = row &* 8 &* chromaStride &+ column &* 8
        func chroma(_ source: UnsafeMutablePointer<UInt8>, _ target: UnsafeMutablePointer<UInt8>) {
            HalfSamplePrediction.predict(
                source,
                width: chromaStride,
                height: chromaHeight,
                x: column &* 16 &+ chromaX,
                y: row &* 16 &+ chromaY,
                rounding: rounding,
                into: target + at,
                stride: chromaStride
            )
        }
        chroma(reference.cb, frame.cb)
        chroma(reference.cr, frame.cr)
    }
}
