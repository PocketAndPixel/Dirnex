// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ P-pictures); nothing here is FFmpeg's.

/// What a P-picture keeps about each block for its neighbours and its loop filter (docs/VC1-VIDEO.md
/// ▸ The loop filter in P-pictures), a byte a block: the quarters its residual covers, whether it is
/// intra, and the edges its transform parts make inside it.
enum VC1Edges {
    static let topLeft: UInt8 = 8
    static let topRight: UInt8 = 4
    static let bottomLeft: UInt8 = 2
    static let bottomRight: UInt8 = 1
    static let coded: UInt8 = 0xF
    static let intra: UInt8 = 0x10
    /// The edge across the middle, between 8×4 or 4×4 parts, and the one down the middle, between 4×8
    /// or 4×4 parts.
    static let horizontalInside: UInt8 = 0x20
    static let verticalInside: UInt8 = 0x40
}

/// A macroblock's place: its row and column, and the indexes of it and of its top-left luma block.
struct VC1MacroblockPlace {
    let row: Int
    let column: Int
    let index: Int
    let lumaIndex: Int
    /// Luma blocks to a row of them.
    let lumaStride: Int

    init(row: Int, column: Int, columns: Int) {
        self.row = row
        self.column = column
        index = row * columns + column
        lumaStride = 2 * columns
        lumaIndex = 2 * row * lumaStride + 2 * column
    }

    /// The index of luma block `block`, 0 to 3.
    func luma(_ block: Int) -> Int {
        lumaIndex + (block >> 1) * lumaStride + (block & 1)
    }
}

/// One P-picture's macroblock layer (ST 421 §7.1.3.2 and §8.3): each macroblock's vectors, its
/// prediction from the reference picture, and its intra and inter blocks.
struct VC1PredictedPicture {
    let buffers: VC1Buffers
    let frame: VC1Frame
    let inter: VC1InterHeader
    /// TRANSACFRM's intra set, for intra luma blocks, and its inter set, for intra chroma blocks and
    /// every inter block.
    let intraSet: VC1CodingSet
    let interSet: VC1CodingSet
    var blocks: VC1BlockReader
    let dcStep: Int32
    /// The step of an intra block's AC levels (§8.1.3.8), which every coefficient of an inter block
    /// takes too.
    let dequantizer: VC1Dequantizer
    /// RND (§8.3.7).
    let rounding: Int32
    let fastChroma: Bool
    let vectorCode: VC1Code
    let patternCode: VC1Code
    /// Which of the transform type codes the picture reads.
    let rate: Int
    /// The reference picture's planes.
    let lumaPlane: VC1MotionCompensation.Plane
    let cbPlane: VC1MotionCompensation.Plane
    let crPlane: VC1MotionCompensation.Plane

    init(
        buffers: VC1Buffers,
        frame: VC1Frame,
        reference: VC1Frame,
        header: VC1PictureHeader,
        inter: VC1InterHeader,
        rounding: Int32,
        fastChroma: Bool
    ) {
        self.buffers = buffers
        self.frame = frame
        self.inter = inter
        self.rounding = rounding
        self.fastChroma = fastChroma
        let quantizer = header.quantizer
        intraSet = VC1Codes.set(
            index: header.chromaCodingSet,
            intra: true,
            quantizerIndex: header.quantizerIndex
        )
        interSet = VC1Codes.set(
            index: header.chromaCodingSet,
            intra: false,
            quantizerIndex: header.quantizerIndex
        )
        blocks = VC1BlockReader(quantizer: quantizer, highMotionDC: header.highMotionDC)
        dcStep = Int32(VC1IntraPicture.dcStep(quantizer))
        dequantizer = VC1Dequantizer(
            scale: Int32(2 * quantizer + (header.halfStep ? 1 : 0)),
            offset: header.uniform ? 0 : Int32(quantizer)
        )
        vectorCode = VC1Codes.motionVector[inter.vectorCode]
        patternCode = VC1Codes.interPattern[inter.patternCode]
        rate = VC1Codes.rate(quantizer: quantizer)
        let width = buffers.lumaStride, height = buffers.lumaRows
        lumaPlane = .init(samples: reference.luma, stride: width, width: width, height: height)
        cbPlane = .init(
            samples: reference.cb,
            stride: width / 2,
            width: width / 2,
            height: height / 2
        )
        crPlane = .init(
            samples: reference.cr,
            stride: width / 2,
            width: width / 2,
            height: height / 2
        )
    }

    /// Decodes every macroblock into the frame. False when the bits ran out or broke a code first, or
    /// when a block was damaged; the macroblocks from a break on repeat the reference.
    mutating func decode(_ reader: inout VC1BitReader) -> Bool {
        for row in 0..<buffers.rows {
            for column in 0..<buffers.columns {
                let place = VC1MacroblockPlace(row: row, column: column, columns: buffers.columns)
                guard decodeMacroblock(&reader, place), !reader.isOverrun else {
                    repeatReference(from: place.index)
                    return false
                }
            }
        }
        return !blocks.damaged
    }

    /// One macroblock (Table 29): MVMODEBIT and SKIPMBBIT when their planes are raw, then the
    /// macroblock of one vector or four, skipped or not.
    private mutating func decodeMacroblock(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        let fourVectors = inter.fourVectorCoding == .raw ? reader.readBit() : buffers.fourVector[
            place.index
        ] != 0
        let skipped = inter.skipCoding == .raw ? reader.readBit() : buffers.skipped[place.index] != 0
        // Every block starts inter, uncoded and with a DC of 0, as its neighbours see it.
        let chroma = buffers.columns * buffers.rows
        for block in 0..<4 {
            buffers.lumaEdges[place.luma(block)] = 0
            buffers.lumaDC[place.luma(block)] = 0
        }
        for plane in 0..<2 {
            buffers.chromaEdges[plane * chroma + place.index] = 0
            buffers.chromaDC[plane * chroma + place.index] = 0
        }
        if fourVectors {
            return skipped ? skipFourVectors(&reader, place) : decodeFourVectors(&reader, place)
        }
        if skipped {
            let vector = predictVector(&reader, place, block: 0, oneVector: true, .zero)
            storeVector(vector, place, blocks: 0..<4)
            compensateLuma(place, block: nil, vector: vector)
            compensateChroma(place, vector: vector)
            return true
        }
        return decodeOneVector(&reader, place)
    }

    /// A macroblock of one vector (§8.3.5.1): MVDATA, then ACPRED, CBPCY and TTMB as it asks.
    private mutating func decodeOneVector(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        guard let difference = readDifference(&reader) else { return false }
        let intra = difference.intra
        let vector = intra ? .zero : predictVector(
            &reader,
            place,
            block: 0,
            oneVector: true,
            difference
        )
        storeVector(vector, place, blocks: 0..<4)
        var acPrediction = false, pattern = 0
        if intra, !difference.more {
            acPrediction = reader.readBit()
        } else if difference.more {
            if intra { acPrediction = reader.readBit() }
            pattern = patternCode.read(&reader)
            guard pattern >= 0 else { return false }
        }
        if intra {
            buffers.chromaVectors[2 * place.index] = 0
            buffers.chromaVectors[2 * place.index + 1] = 0
            markIntra(place, blocks: 0x3F)
            for block in 0..<6 {
                let coded = pattern >> (5 - block) & 1 != 0
                guard decodeIntraBlock(
                    &reader,
                    place,
                    block: block,
                    coded: coded,
                    acPrediction: acPrediction
                )
                else { return false }
            }
            return true
        }
        var transform = VC1TransformChoice.frame(0)
        if difference.more {
            guard let choice = readTransformChoice(&reader) else { return false }
            transform = choice
        }
        compensateLuma(place, block: nil, vector: vector)
        compensateChroma(place, vector: vector)
        for block in 0..<6 where pattern >> (5 - block) & 1 != 0 {
            guard decodeInterBlock(&reader, place, block: block, &transform) else { return false }
        }
        return true
    }

    /// A macroblock of four vectors (§8.3.5.2): CBPCY, then a BLKMVDATA for each coded luma block,
    /// then, unless nothing is intra or coded, ACPRED and TTMB as it asks and the blocks.
    private mutating func decodeFourVectors(
        _ reader: inout VC1BitReader,
        _ place: VC1MacroblockPlace
    ) -> Bool {
        let pattern = patternCode.read(&reader)
        guard pattern >= 0 else { return false }
        var intra = 0, coded = 0, intraCount = 0
        for block in 0..<4 {
            var difference = VC1VectorDifference.zero
            if pattern >> (5 - block) & 1 != 0 {
                guard let read = readDifference(&reader) else { return false }
                difference = read
            }
            if difference.more { coded |= 1 << block }
            if difference.intra {
                intra |= 1 << block
                intraCount += 1
                storeVector(.zero, place, blocks: block..<block + 1)
                markIntra(place, blocks: 1 << block)
            } else {
                let vector = predictVector(
                    &reader,
                    place,
                    block: block,
                    oneVector: false,
                    difference
                )
                storeVector(vector, place, blocks: block..<block + 1)
                compensateLuma(place, block: block, vector: vector)
            }
        }
        coded |= (pattern >> 1 & 1) << 4 | (pattern & 1) << 5
        if intraCount >= 3 {
            intra |= 0x30
            markIntra(place, blocks: 0x30)
            buffers.chromaVectors[2 * place.index] = 0
            buffers.chromaVectors[2 * place.index + 1] = 0
        } else {
            compensateChroma(place, vector: chromaSource(place, intra: intra))
        }
        let codedInter = coded & ~intra != 0
        guard intra != 0 || codedInter else { return true }
        let acPrediction = hasIntraNeighbour(place, intra: intra) ? reader.readBit() : false
        var transform = VC1TransformChoice.frame(0)
        if codedInter {
            guard let choice = readTransformChoice(&reader) else { return false }
            transform = choice
        }
        for block in 0..<6 {
            let blockCoded = coded >> block & 1 != 0
            if intra >> block & 1 != 0 {
                guard decodeIntraBlock(
                    &reader,
                    place,
                    block: block,
                    coded: blockCoded,
                    acPrediction: acPrediction
                )
                else { return false }
            } else if blockCoded {
                guard decodeInterBlock(&reader, place, block: block, &transform) else { return false }
            }
        }
        return true
    }
}

/// Skipped macroblocks and the intra marks, apart from the struct's body for its length.
extension VC1PredictedPicture {
    /// A skipped macroblock of four vectors: each luma block's predicted vector, no residual.
    private mutating func skipFourVectors(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        for block in 0..<4 {
            let vector = predictVector(&reader, place, block: block, oneVector: false, .zero)
            storeVector(vector, place, blocks: block..<block + 1)
            compensateLuma(place, block: block, vector: vector)
        }
        compensateChroma(place, vector: chromaSource(place, intra: 0))
        return true
    }

    /// Marks the blocks in `blocks` (bit n for block n) intra, for their neighbours.
    private func markIntra(_ place: VC1MacroblockPlace, blocks: Int) {
        for block in 0..<4 where blocks >> block & 1 != 0 {
            buffers.lumaEdges[place.luma(block)] = VC1Edges.intra
        }
        let chroma = buffers.columns * buffers.rows
        for plane in 0..<2 where blocks >> (4 + plane) & 1 != 0 {
            buffers.chromaEdges[plane * chroma + place.index] = VC1Edges.intra
        }
    }

    /// Whether ACPRED is coded in a macroblock of four vectors: when an intra block among `intra` has
    /// an intra block above it or to its left.
    private func hasIntraNeighbour(_ place: VC1MacroblockPlace, intra: Int) -> Bool {
        for block in 0..<6 where intra >> block & 1 != 0 {
            let neighbours = intraNeighbours(place, block: block)
            if neighbours.top || neighbours.left { return true }
        }
        return false
    }

    /// Gives the macroblocks from `index` on the reference's samples, with no residual or vector.
    private func repeatReference(from index: Int) {
        let columns = buffers.columns, chroma = columns * buffers.rows
        for macroblock in index..<chroma {
            let place = VC1MacroblockPlace(
                row: macroblock / columns,
                column: macroblock % columns,
                columns: columns
            )
            for block in 0..<4 {
                buffers.lumaEdges[place.luma(block)] = 0
                buffers.vectors[2 * place.luma(block)] = 0
                buffers.vectors[2 * place.luma(block) + 1] = 0
            }
            buffers.chromaEdges[macroblock] = 0
            buffers.chromaEdges[chroma + macroblock] = 0
            buffers.chromaVectors[2 * macroblock] = 0
            buffers.chromaVectors[2 * macroblock + 1] = 0
            compensateLuma(place, block: nil, vector: .zero)
            compensateChroma(place, vector: .zero)
        }
    }
}
