// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Intra macroblocks); nothing here is FFmpeg's.

/// One I-picture's macroblock layer (ST 421 §7.1.3.1 and §8.1): for each macroblock its coded block
/// pattern and AC prediction flag, then six blocks, each a predicted DC, run-level AC coefficients, an
/// AC prediction, dequantization and the inverse transform.
struct VC1IntraPicture {
    private let buffers: VC1Buffers
    private let frame: VC1Frame
    private let lumaSet: VC1CodingSet
    private let chromaSet: VC1CodingSet
    private var blocks: VC1BlockReader
    /// DCStepSize (§8.1.3.3) and the DC an absent neighbour predicts: `(1024 + step / 2) / step`, or 0
    /// under overlap smoothing, whose samples carry no 128 until it is done (Figure 39).
    private let dcStep: Int32
    private let absentDC: Int32
    /// Overlap smoothing follows (§8.5.1), so the blocks go to `buffers.smoothing` unclamped.
    private let overlapped: Bool
    /// `2 · PQUANT + HALFQP`, and PQUANT under the non-uniform quantizer or 0 under the uniform one
    /// (§8.1.3.8).
    private let doubleQuant: Int32
    private let quantScale: Int32

    init(buffers: VC1Buffers, frame: VC1Frame, header: VC1PictureHeader, overlapped: Bool = false) {
        self.buffers = buffers
        self.frame = frame
        self.overlapped = overlapped
        lumaSet = VC1Codes.set(
            index: header.lumaCodingSet,
            intra: true,
            quantizerIndex: header.quantizerIndex
        )
        chromaSet = VC1Codes.set(
            index: header.chromaCodingSet,
            intra: false,
            quantizerIndex: header.quantizerIndex
        )
        blocks = VC1BlockReader(quantizer: header.quantizer, highMotionDC: header.highMotionDC)
        let quantizer = header.quantizer
        let step = VC1IntraPicture.dcStep(quantizer)
        dcStep = Int32(step)
        absentDC = overlapped ? 0 : Int32((1024 + step / 2) / step)
        doubleQuant = Int32(2 * quantizer + (header.halfStep ? 1 : 0))
        quantScale = header.uniform ? 0 : Int32(quantizer)
    }

    /// DCStepSize (§8.1.3.3) for PQUANT `quantizer`.
    static func dcStep(_ quantizer: Int) -> Int {
        switch quantizer {
        case 1, 2: 2 * quantizer
        case 3, 4: 8
        default: quantizer / 2 + 6
        }
    }

    /// Decodes every macroblock into the frame, or under overlap smoothing into `buffers.smoothing`.
    /// False when the bits ran out or broke a code first, or when a block was damaged; the macroblocks
    /// after a break keep what the frame held.
    mutating func decode(_ reader: inout VC1BitReader) -> Bool {
        for row in 0..<buffers.rows {
            for column in 0..<buffers.columns {
                guard decodeMacroblock(&reader, row: row, column: column), !reader.isOverrun else {
                    if overlapped { keep(from: row * buffers.columns + column) }
                    return false
                }
            }
        }
        return !blocks.damaged
    }

    /// Puts the frame's samples, less 128, into `buffers.smoothing` for the macroblocks from `index` on,
    /// so that smoothing gives them back.
    private func keep(from index: Int) {
        let planes = [
            (frame.luma, buffers.lumaStride, 16),
            (frame.cb, buffers.chromaStride, 8),
            (frame.cr, buffers.chromaStride, 8)
        ]
        for (plane, (samples, stride, size)) in planes.enumerated() {
            let signed = buffers.smoothing(plane)
            for macroblock in index..<buffers.columns * buffers.rows {
                let corner = macroblock / buffers.columns * size * stride + macroblock % buffers.columns * size
                for row in 0..<size {
                    for column in 0..<size {
                        let at = corner + row * stride + column
                        signed[at] = Int16(samples[at]) - 128
                    }
                }
            }
        }
    }

    /// One macroblock (§7.1.3.1): CBPCY, ACPRED, then the four luma blocks and Cb and Cr.
    private mutating func decodeMacroblock(_ reader: inout VC1BitReader, row: Int, column: Int) -> Bool {
        let pattern = VC1Codes.intraPattern.read(&reader)
        guard pattern >= 0 else { return false }
        let acPrediction = reader.readBit()
        let lumaColumns = 2 * buffers.columns
        for block in 0..<4 {
            let x = 2 * column + (block & 1), y = 2 * row + (block >> 1)
            let coded = codedLuma(pattern >> (5 - block) & 1, x: x, y: y)
            let place = BlockPlace(
                index: y * lumaColumns + x, blocksPerRow: lumaColumns, x: x, y: y,
                dc: buffers.lumaDC, ac: buffers.lumaAC
            )
            guard decodeBlock(&reader, place, coded: coded, acPrediction: acPrediction, luma: true) else {
                return false
            }
            put(plane: 0, at: (y * buffers.lumaStride + x) * 8, stride: buffers.lumaStride)
        }
        let chromaBlocks = buffers.columns * buffers.rows
        for plane in 0..<2 {
            let place = BlockPlace(
                index: plane * chromaBlocks + row * buffers.columns + column,
                blocksPerRow: buffers.columns,
                x: column, y: row, dc: buffers.chromaDC, ac: buffers.chromaAC
            )
            let coded = pattern >> (1 - plane) & 1 != 0
            guard decodeBlock(&reader, place, coded: coded, acPrediction: acPrediction, luma: false) else {
                return false
            }
            put(
                plane: 1 + plane,
                at: (row * buffers.chromaStride + column) * 8,
                stride: buffers.chromaStride
            )
        }
        return true
    }

    /// A luma block's coded flag (§8.1.2.1, Figure 34): CBPCY's bit for it, exclusive-or the prediction from the
    /// left (a), top-left (b) and top (c) blocks, which is `a` when b and c agree and `c` otherwise.
    /// A block outside the picture counts as not coded.
    private func codedLuma(_ bit: Int, x: Int, y: Int) -> Bool {
        let flags = buffers.lumaCoded, stride = 2 * buffers.columns
        let here = y * stride + x
        let left = x > 0 ? flags[here - 1] : 0
        let topLeft = x > 0 && y > 0 ? flags[here - stride - 1] : 0
        let top = y > 0 ? flags[here - stride] : 0
        let coded = (topLeft == top ? left : top) ^ UInt8(bit)
        flags[here] = coded
        return coded != 0
    }

    /// Where a block's predictors are kept: its DC and its first row and column, `blocksPerRow` to a
    /// row of blocks.
    private struct BlockPlace {
        let index: Int
        let blocksPerRow: Int
        let x: Int
        let y: Int
        let dc: UnsafeMutablePointer<Int32>
        let ac: UnsafeMutablePointer<Int32>
    }

    /// Decodes one block's coefficients into `buffers.block` and transforms them into residuals.
    private mutating func decodeBlock(
        _ reader: inout VC1BitReader,
        _ place: BlockPlace,
        coded: Bool,
        acPrediction: Bool,
        luma: Bool
    ) -> Bool {
        buffers.block.initialize(repeating: 0, count: 64)
        guard let difference = blocks.readDCDifference(&reader, luma: luma) else { return false }
        // The DC predictor (§8.1.3.2): top (A), top-left (B) and left (C), an absent one predicting
        // `absentDC`. The direction it picks also picks the AC predictor and the scan.
        let hasTop = place.y > 0, hasLeft = place.x > 0
        let here = place.index, above = place.index - place.blocksPerRow
        let top = hasTop ? place.dc[above] : absentDC
        let topLeft = hasTop && hasLeft ? place.dc[above - 1] : absentDC
        let left = hasLeft ? place.dc[here - 1] : absentDC
        let fromLeft = abs(topLeft - top) <= abs(topLeft - left)
        let dc = (fromLeft ? left : top) + Int32(difference)
        place.dc[here] = dc
        if coded {
            // Table 73: the normal scan, or with AC prediction the horizontal one for a top predictor and
            // the vertical one for a left predictor.
            let scan = buffers.scans + (!acPrediction ? 0 : fromLeft ? 128 : 64)
            guard blocks.readCoefficients(
                &reader, luma ? lumaSet : chromaSet, scan: scan, into: buffers.block, start: 1,
                count: 64
            ) else { return false }
        }
        // AC prediction (§8.1.3.7): from the block the DC came from, when it is in the picture.
        if acPrediction, fromLeft ? hasLeft : hasTop {
            predictAC(
                from: place.ac + (fromLeft ? (here - 1) * 14 + 7 : above * 14),
                fromLeft: fromLeft
            )
        }
        // The first row and column, kept for the blocks below and to the right.
        let stored = place.ac + here * 14, block = buffers.block
        for index in 1..<8 {
            stored[index - 1] = block[index]
            stored[index + 6] = block[index * 8]
        }
        dequantize(dc: dc)
        VC1Transform.inverse8x8(block)
        return true
    }

    /// Adds a neighbour's first column (`fromLeft`) or first row, seven quantized coefficients at
    /// `predictor`, to the block's.
    private func predictAC(from predictor: UnsafeMutablePointer<Int32>, fromLeft: Bool) {
        let block = buffers.block
        for index in 1..<8 {
            block[fromLeft ? index * 8 : index] &+= predictor[index - 1]
        }
    }

    /// Dequantization (§8.1.3.3 and §8.1.3.8): the DC by its step, and each AC level by twice PQUANT
    /// plus HALFQP, and PQUANT more in its direction under the non-uniform quantizer.
    private func dequantize(dc: Int32) {
        let block = buffers.block
        block[0] = dc &* dcStep
        for index in 1..<64 {
            let level = block[index]
            if level > 0 {
                block[index] = level &* doubleQuant &+ quantScale
            } else if level < 0 {
                block[index] = level &* doubleQuant &- quantScale
            }
        }
    }

    /// Writes the residuals in `buffers.block` to plane `plane` (luma, Cb or Cr) at `offset`, clamped
    /// to 0…255: a simple- or main-profile I-picture without overlap smoothing adds no 128
    /// (§8.1.3.10). Under overlap smoothing they go to `buffers.smoothing` as they are.
    private func put(plane: Int, at offset: Int, stride: Int) {
        let block = buffers.block
        if overlapped {
            let signed = buffers.smoothing(plane) + offset
            for row in 0..<8 {
                for column in 0..<8 {
                    signed[row * stride + column] = Int16(
                        truncatingIfNeeded: block[row * 8 + column]
                    )
                }
            }
            return
        }
        let target = (plane == 0 ? frame.luma : plane == 1 ? frame.cb : frame.cr) + offset
        for row in 0..<8 {
            let line = target + row * stride, source = block + row * 8
            for column in 0..<8 {
                line[column] = UInt8(truncatingIfNeeded: min(max(source[column], 0), 255))
            }
        }
    }
}
