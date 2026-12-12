// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Intra blocks in P-pictures and ▸ Inter blocks);
// nothing here is FFmpeg's.

/// Where a macroblock's coded inter blocks get their transform type (§8.3.6.2): TTFRM for the whole
/// picture; TTMB at the macroblock level for every block; TTMB at the block level for the first and
/// TTBLK for each after it.
enum VC1TransformChoice {
    case frame(Int)
    case macroblock(Int, first: Bool)
    case block(Int)
    case eachBlock
}

/// A block's neighbours for intra prediction: where its DC and AC predictors and their steps are
/// kept, and whether the block above it and the one to its left are intra.
struct VC1IntraNeighbours {
    let index: Int
    let stride: Int
    let dc: UnsafeMutablePointer<Int32>
    let ac: UnsafeMutablePointer<Int32>
    let steps: UnsafeMutablePointer<UInt8>
    let top: Bool
    let left: Bool
}

extension VC1PredictedPicture {
    /// TTFRM's type, or TTMB's choice, or nil for bits no code holds.
    mutating func readTransformChoice(_ reader: inout VC1BitReader) -> VC1TransformChoice? {
        if let type = inter.frameTransform { return .frame(type) }
        let symbol = VC1Codes.macroblockTransform[rate].read(&reader)
        guard symbol >= 0 else { return nil }
        return symbol >= 16 ? .macroblock(symbol - 16, first: true) : .block(symbol)
    }

    /// Block `block`'s intra neighbours: inside the picture and intra.
    func intraNeighbours(_ place: VC1MacroblockPlace, block: Int) -> VC1IntraNeighbours {
        if block < 4 {
            let index = place.luma(block), stride = place.lumaStride, edges = buffers.lumaEdges
            let top = place.row > 0 || block >= 2, left = place.column > 0 || block & 1 == 1
            return VC1IntraNeighbours(
                index: index, stride: stride, dc: buffers.lumaDC, ac: buffers.lumaAC,
                steps: buffers.lumaSteps,
                top: top && edges[index - stride] & VC1Edges.intra != 0,
                left: left && edges[index - 1] & VC1Edges.intra != 0
            )
        }
        let columns = buffers.columns
        let index = (block - 4) * columns * buffers.rows + place.index, edges = buffers.chromaEdges
        return VC1IntraNeighbours(
            index: index, stride: columns, dc: buffers.chromaDC, ac: buffers.chromaAC,
            steps: buffers.chromaSteps,
            top: place.row > 0 && edges[index - columns] & VC1Edges.intra != 0,
            left: place.column > 0 && edges[index - 1] & VC1Edges.intra != 0
        )
    }

    /// Where block `block`'s samples go, and their stride.
    private func target(_ place: VC1MacroblockPlace, block: Int) -> UnsafeMutablePointer<UInt8> {
        switch block {
        case 0..<4:
            frame.luma + (place.row * 16 + (block >> 1) * 8) * buffers.lumaStride + place.column * 16
                + (block & 1) * 8
        case 4: frame.cb + place.row * 8 * buffers.chromaStride + place.column * 8
        default: frame.cr + place.row * 8 * buffers.chromaStride + place.column * 8
        }
    }

    /// Where block `block`'s unclamped samples go under overlap smoothing, at its place in the frame.
    private func smoothingTarget(_ place: VC1MacroblockPlace, block: Int) -> UnsafeMutablePointer<
        Int16
    > {
        if block < 4 {
            return buffers.smoothing(0) + (place.row * 16 + (block >> 1) * 8) * buffers.lumaStride
                + place.column * 16 + (block & 1) * 8
        }
        return buffers.smoothing(block - 3) + place.row * 8 * buffers.chromaStride + place.column * 8
    }

    private func setEdges(_ place: VC1MacroblockPlace, block: Int, _ edges: UInt8) {
        if block < 4 {
            buffers.lumaEdges[place.luma(block)] = edges
        } else {
            buffers.chromaEdges[(block - 4) * buffers.columns * buffers.rows + place.index] = edges
        }
    }

    /// An intra block of a P-picture (§8.3.6.1), written over the prediction with 128 added, or under
    /// overlap smoothing to `buffers.smoothing` as it is. Its predictors are scaled from their
    /// blocks' steps to its own (§8.1.3.9).
    mutating func decodeIntraBlock(
        _ reader: inout VC1BitReader,
        _ place: VC1MacroblockPlace,
        block number: Int,
        coded: Bool,
        acPrediction: Bool
    ) -> Bool {
        let luma = number < 4, block = buffers.block
        let neighbours = intraNeighbours(place, block: number)
        block.initialize(repeating: 0, count: 64)
        guard let difference = blocks.readDCDifference(&reader, luma: luma) else { return false }
        // The DC predictor: as in an I-picture from intra neighbours only, an inter B being 0, each
        // candidate scaled from its block's DCStepSize to this one's.
        let here = neighbours.index, above = here - neighbours.stride, dcs = neighbours.dc
        let steps = neighbours.steps, step = dequantizer.scale, currentDC = dcStep
        func candidate(_ index: Int) -> Int32 {
            VC1Rescale.scale(
                dcs[index],
                from: Int32(VC1IntraPicture.dcStep(Int(steps[index] >> 1))),
                to: currentDC
            )
        }
        let top = neighbours.top ? candidate(above) : 0, left = neighbours.left ? candidate(here - 1) : 0
        let fromLeft = neighbours.left
            && (
                !neighbours.top || abs(top - candidate(above - 1)) <= abs(
                    candidate(above - 1) - left
                )
            )
        let prediction = fromLeft ? left : top
        let dc = prediction + Int32(difference)
        dcs[here] = dc
        steps[here] = UInt8(truncatingIfNeeded: step)
        if coded {
            guard blocks.readCoefficients(
                &reader, luma ? intraSet : interSet, scan: buffers.interScans, into: block,
                start: 1, count: 64
            ) else { return false }
        }
        // AC prediction from the DC's neighbour, when either neighbour is intra, scaled from its
        // double_quant − 1 to this block's.
        if acPrediction, neighbours.top || neighbours.left {
            let source = fromLeft ? here - 1 : above
            let predictor = neighbours.ac + source * 14 + (fromLeft ? 7 : 0)
            let from = Int32(steps[source]) - 1
            for index in 1..<8 {
                block[fromLeft ? index * 8 : index] &+= VC1Rescale.scale(
                    predictor[index - 1],
                    from: from,
                    to: step - 1
                )
            }
        }
        let stored = neighbours.ac + here * 14
        for index in 1..<8 {
            stored[index - 1] = block[index]
            stored[index + 6] = block[index * 8]
        }
        block[0] = dc &* dcStep
        for index in 1..<64 where block[index] != 0 {
            block[index] = dequantizer.apply(block[index])
        }
        VC1Transform.inverse8x8(block)
        let stride = luma ? buffers.lumaStride : buffers.chromaStride
        if overlapped {
            let signed = smoothingTarget(place, block: number)
            for row in 0..<8 {
                for column in 0..<8 {
                    signed[row * stride + column] = Int16(
                        truncatingIfNeeded: block[row * 8 + column]
                    )
                }
            }
            setEdges(place, block: number, VC1Edges.coded | VC1Edges.intra)
            return true
        }
        let output = target(place, block: number)
        for row in 0..<8 {
            let line = output + row * stride, source = block + row * 8
            for column in 0..<8 {
                line[column] = UInt8(truncatingIfNeeded: min(max(source[column] &+ 128, 0), 255))
            }
        }
        setEdges(place, block: number, VC1Edges.coded | VC1Edges.intra)
        return true
    }

    /// A coded inter block (§8.3.6.2): its transform type and coded parts, then each part's
    /// coefficients, transformed and added to the prediction.
    mutating func decodeInterBlock(
        _ reader: inout VC1BitReader,
        _ place: VC1MacroblockPlace,
        block number: Int,
        _ choice: inout VC1TransformChoice
    ) -> Bool {
        let type: Int, readsParts: Bool
        switch choice {
        case let .frame(frameType):
            type = frameType
            readsParts = true
        case let .macroblock(macroblockType, first):
            type = macroblockType
            readsParts = !first
            choice = .macroblock(macroblockType, first: false)
        case let .block(blockType):
            type = blockType
            readsParts = false
            choice = .eachBlock
        case .eachBlock:
            type = VC1Codes.blockTransform[rate].read(&reader)
            guard type >= 0 else { return false }
            readsParts = false
        }
        guard let parts = readParts(&reader, type: type, readsParts: readsParts),
              let edges = readResidual(
                  &reader, type: type, parts: parts, into: target(place, block: number),
                  stride: number < 4 ? buffers.lumaStride : buffers.chromaStride
              )
        else { return false }
        setEdges(place, block: number, edges)
        return true
    }

    /// Which parts of a block of transform `type` are coded: 1 for an 8×8 block; SUBBLKPAT's pattern
    /// for a 4×4 one; and for an 8×4 or 4×8 one, bit 1 for the first (top or left) and bit 0 for the
    /// second, from the type or, with `readsParts`, from Table 68's code.
    private func readParts(_ reader: inout VC1BitReader, type: Int, readsParts: Bool) -> Int? {
        switch type {
        case 0:
            return 1
        case 7:
            let pattern = VC1Codes.subblockPattern[rate].read(&reader)
            return pattern > 0 ? pattern : nil
        default:
            guard readsParts else { return (type - 1) % 3 + 1 } // 1 and 4 the second, 2 and 5 the first
            // 0 both, 10 the second only, 11 the first only.
            return !reader.readBit() ? 3 : reader.readBit() ? 2 : 1
        }
    }

    /// Reads the coded parts' coefficients, transforms each and adds it to `target`. Returns the
    /// block's edge facts, or nil for bits no code holds.
    private mutating func readResidual(
        _ reader: inout VC1BitReader,
        type: Int,
        parts: Int,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) -> UInt8? {
        let block = buffers.block, scans = buffers.interScans
        block.initialize(repeating: 0, count: 64)
        func read(_ reader: inout VC1BitReader, _ scan: Int, at offset: Int, count: Int) -> Bool {
            blocks.readCoefficients(
                &reader, interSet, scan: scans + scan, into: block + offset, start: 0, count: count,
                dequantize: dequantizer
            )
        }
        let top = VC1Edges.topLeft | VC1Edges.topRight, bottom = VC1Edges.bottomLeft | VC1Edges.bottomRight
        let left = VC1Edges.topLeft | VC1Edges.bottomLeft, right = VC1Edges.topRight | VC1Edges.bottomRight
        switch type {
        case 0:
            guard read(&reader, 0, at: 0, count: 64) else { return nil }
            VC1Transform.add8x8(block, to: target, stride: stride)
            return VC1Edges.coded
        case 1...3:
            var edges = VC1Edges.horizontalInside
            for part in 0..<2 where parts & (2 >> part) != 0 {
                guard read(&reader, 64, at: part * 32, count: 32) else { return nil }
                VC1Transform.add8x4(
                    block + part * 32,
                    to: target + part * 4 * stride,
                    stride: stride
                )
                edges |= part == 0 ? top : bottom
            }
            return edges
        case 4...6:
            var edges = VC1Edges.verticalInside
            for part in 0..<2 where parts & (2 >> part) != 0 {
                guard read(&reader, 96, at: part * 4, count: 32) else { return nil }
                VC1Transform.add4x8(block + part * 4, to: target + part * 4, stride: stride)
                edges |= part == 0 ? left : right
            }
            return edges
        default:
            for part in 0..<4 where parts & (8 >> part) != 0 {
                let offset = (part & 1) * 4 + (part & 2) * 16
                guard read(&reader, 128, at: offset, count: 16) else { return nil }
                VC1Transform.add4x4(
                    block + offset, to: target + (part & 1) * 4 + (part & 2) * 2 * stride,
                    stride: stride
                )
            }
            return UInt8(parts) | VC1Edges.horizontalInside | VC1Edges.verticalInside
        }
    }
}
