// Written from docs/MPEG4-VIDEO.md ▸ B-pictures (The macroblock, Direct mode, Prediction and Video
// packets), which describes FFmpeg's decoder in our own words. Nothing here is translated from
// FFmpeg's code. It reuses the vector codes, inter blocks and half-pel prediction this target ports
// from Android's decoder, which decodes no B-pictures.

extension PictureDecoder {
    /// How a B-macroblock predicts, from its type code.
    enum BidirectionalType {
        case direct, interpolated, backward, forward
    }

    /// Decodes one macroblock of a B-plane into the picture. False on a code error.
    mutating func decodeBidirectionalMacroblock(quantiser: inout Int) -> Bool {
        let number = macroblock
        if column == 0 {
            lastForward = (0, 0)
            lastBackward = (0, 0)
        }
        let colocated = buffers.modes[number]
        guard colocated != Mode.skipped else {
            copySkippedMacroblock()
            return true
        }
        var type = BidirectionalType.direct
        var codedBlocks = 0
        var deltaCoded = false
        if !reader.readBit() {
            let patternAbsent = reader.readBit()
            guard let read = readBidirectionalType() else { return false }
            type = read
            if !patternAbsent { codedBlocks = reader.read(6) }
            if type != .direct, codedBlocks != 0, reader.readBit() {
                quantiser = min(max(quantiser + (reader.readBit() ? 2 : -2), 1), 31)
            }
            deltaCoded = type == .direct
        }
        buffers.quantisers[number] = Int16(quantiser)
        guard let fourVectors = readBidirectionalVectors(
            type,
            deltaCoded: deltaCoded,
            colocated: colocated
        ) else { return false }
        predictBidirectional(type, fourVectors: fourVectors)
        return addBidirectionalResidual(codedBlocks)
    }

    /// Decodes the macroblocks from `start` that the future reference skipped, which take no bits,
    /// up to `end` or the first one it did not skip. Returns the first macroblock left.
    mutating func skipColocated(from start: Int, to end: Int) -> Int {
        var number = start
        while number < end, buffers.modes[number] == Mode.skipped {
            moveTo(number)
            copySkippedMacroblock()
            number &+= 1
        }
        return number
    }

    /// Direct mode's forward and backward vector, for one component of the future reference's
    /// vector and of the delta. Both divisions truncate toward zero, as Swift's do.
    @inline(__always)
    static func directVector(
        _ colocated: Int,
        delta: Int,
        timing: DirectTiming
    ) -> (forward: Int, backward: Int) {
        let forward = colocated &* timing.fromPast / timing.between &+ delta
        guard delta == 0 else { return (forward, forward &- colocated) }
        return (forward, colocated &* (timing.fromPast &- timing.between) / timing.between)
    }

    /// The type code: `1` direct, `01` interpolated, `001` backward, `0001` forward.
    private mutating func readBidirectionalType() -> BidirectionalType? {
        let code = reader.peek(4)
        if code >= 8 {
            reader.skip(1)
            return .direct
        }
        if code >= 4 {
            reader.skip(2)
            return .interpolated
        }
        if code >= 2 {
            reader.skip(3)
            return .backward
        }
        guard code == 1 else { return nil }
        reader.skip(4)
        return .forward
    }

    /// Reads the macroblock's vectors into `bidirectionalVectors`, or works direct mode's out from
    /// the future reference's. Returns whether each luma block has a vector of its own, or nil on a
    /// code error.
    private mutating func readBidirectionalVectors(
        _ type: BidirectionalType,
        deltaCoded: Bool,
        colocated: UInt8
    ) -> Bool? {
        let vectors = buffers.bidirectionalVectors
        if type == .forward || type == .interpolated {
            guard let x = readVector(lastForward.x, header.forwardCode),
                  let y = readVector(lastForward.y, header.forwardCode)
            else { return nil }
            lastForward = (x, y)
            vectors[0] = x
            vectors[4] = y
        }
        if type == .backward || type == .interpolated {
            guard let x = readVector(lastBackward.x, header.backwardCode),
                  let y = readVector(lastBackward.y, header.backwardCode)
            else { return nil }
            lastBackward = (x, y)
            vectors[8] = x
            vectors[12] = y
        }
        guard type == .direct else { return false }
        var deltaX = 0, deltaY = 0
        if deltaCoded {
            guard let x = readVector(0, 1), let y = readVector(0, 1) else { return nil }
            deltaX = x
            deltaY = y
        }
        let fourVectors = colocated == Mode.inter4V || colocated == 0x15
        let intra = colocated & Mode.intraMask != 0
        let vectorsPerRow = columns &* 2
        let base = (column << 1) &+ (row << 1) &* vectorsPerRow
        for block in 0..<(fourVectors ? 4 : 1) {
            let at = base &+ (block & 1) &+ (block >> 1) &* vectorsPerRow
            let colocatedX = intra ? 0 : Int(buffers.vectorsX[at])
            let colocatedY = intra ? 0 : Int(buffers.vectorsY[at])
            let x = Self.directVector(colocatedX, delta: deltaX, timing: timing)
            let y = Self.directVector(colocatedY, delta: deltaY, timing: timing)
            vectors[block] = x.forward
            vectors[4 &+ block] = y.forward
            vectors[8 &+ block] = x.backward
            vectors[12 &+ block] = y.backward
        }
        return fourVectors
    }

    /// A vector component: its difference added to `predicted`, wrapped into the code's range.
    @inline(__always)
    private mutating func readVector(_ predicted: Int, _ code: Int) -> Int? {
        guard let difference = readVectorDifference(code) else { return nil }
        return Self.wrap(predicted, difference, code: code)
    }

    /// Predicts the macroblock into `prediction`, averaging the two directions when it uses both.
    private func predictBidirectional(_ type: BidirectionalType, fourVectors: Bool) {
        let vectors = buffers.bidirectionalVectors
        let prediction = buffers.prediction
        switch type {
        case .forward:
            predict(from: reference, vectors, fourVectors: fourVectors, into: prediction)
        case .backward:
            predict(from: future, vectors + 8, fourVectors: fourVectors, into: prediction)
        case .interpolated, .direct:
            let backward = buffers.backwardPrediction
            predict(from: reference, vectors, fourVectors: fourVectors, into: prediction)
            predict(from: future, vectors + 8, fourVectors: fourVectors, into: backward)
            for index in 0..<384 {
                let sum = Int(prediction[index]) &+ Int(backward[index]) &+ 1
                prediction[index] = UInt8(truncatingIfNeeded: sum >> 1)
            }
        }
    }

    /// Predicts the macroblock from `frame` into a buffer laid out as `prediction`, with one vector
    /// for the whole macroblock or one per luma block: x at `vectors[0...3]`, y at `vectors[4...7]`.
    /// The rounding type is 0, as in every B-plane.
    private func predict(
        from frame: Frame,
        _ vectors: UnsafeMutablePointer<Int>,
        fourVectors: Bool,
        into target: UnsafeMutablePointer<UInt8>
    ) {
        let left = column << 4
        let top = row << 4
        var sumX = 0, sumY = 0
        for block in 0..<4 {
            let index = fourVectors ? block : 0
            let vectorX = vectors[index], vectorY = vectors[4 &+ index]
            sumX &+= vectorX
            sumY &+= vectorY
            let blockLeft = left &+ (block & 1) &* 8
            let blockTop = top &+ (block >> 1) &* 8
            Self.predictBlock(
                frame.luma, width: width, height: height,
                x: (blockLeft << 1) &+ vectorX, y: (blockTop << 1) &+ vectorY,
                rounding: 1, into: target + ((block >> 1) &* 128 &+ (block & 1) &* 8), stride: 16
            )
        }
        let chromaX = fourVectors ? Self.chromaVector(sum: sumX) : Self.chromaVector(vectors[0])
        let chromaY = fourVectors ? Self.chromaVector(sum: sumY) : Self.chromaVector(vectors[4])
        for plane in 0..<2 {
            Self.predictBlock(
                plane == 0 ? frame.cb : frame.cr, width: width >> 1, height: height >> 1,
                x: left &+ chromaX, y: top &+ chromaY,
                rounding: 1, into: target + (256 &+ plane &* 8), stride: 16
            )
        }
    }

    /// Adds each coded block's residual to the prediction in the picture, and copies the prediction
    /// of the others. False on a code error.
    private mutating func addBidirectionalResidual(_ codedBlocks: Int) -> Bool {
        let prediction = buffers.prediction
        for component in 0..<6 {
            let (target, stride) = destination(component)
            let source = prediction + (
                component < 4
                    ? (component >> 1) &* 128 &+ (component & 1) &* 8
                    : 256 &+ (component &- 4) &* 8
            )
            if (codedBlocks >> (5 &- component)) & 1 != 0 {
                guard decodeInterBlock(component) else { return false }
                InverseTransform.add(
                    buffers.blocks + component &* 64, buffers.transform,
                    prediction: source, predictionStride: 16,
                    into: target, stride: stride
                )
            } else {
                for line in 0..<8 {
                    (target + line &* stride).update(from: source + line &* 16, count: 8)
                }
            }
        }
        return true
    }
}
