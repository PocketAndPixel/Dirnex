// Written from docs/MPEG4-VIDEO.md ▸ B-pictures (The macroblock, Direct mode, Prediction and Video
// packets), ▸ Quarter-pel ▸ The macroblock and ▸ Interlacing (The macroblock in a B-plane and Field
// direct mode), which describe FFmpeg's decoder in our own words. Nothing here is translated from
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
            forwardPredictions = VectorPredictions()
            backwardPredictions = VectorPredictions()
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
        fieldTransform = false
        var fields: FieldReferences?
        if interlaced {
            fieldTransform = codedBlocks != 0 && reader.readBit()
            if type != .direct, reader.readBit() { fields = readFieldReferences(type) }
        }
        let motion: (forward: MacroblockMotion, backward: MacroblockMotion)?
        if type == .direct {
            motion = directMotion(deltaCoded: deltaCoded, colocated: colocated)
        } else {
            motion = readBidirectionalMotion(type, fields: fields)
        }
        guard let motion else { return false }
        predictBidirectional(type, motion.forward, motion.backward)
        return addResidual(codedBlocks)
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
    /// vector and of the delta, `fromPast` (TRB) and `between` (TRD) apart. Both divisions truncate
    /// toward zero, as Swift's do.
    @inline(__always)
    static func directVector(
        _ colocated: Int,
        delta: Int,
        fromPast: Int,
        between: Int
    ) -> (forward: Int, backward: Int) {
        let forward = colocated &* fromPast / between &+ delta
        guard delta == 0 else { return (forward, forward &- colocated) }
        return (forward, colocated &* (fromPast &- between) / between)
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

    /// The reference fields a field-predicted macroblock's directions read, top and bottom.
    struct FieldReferences {
        var forward = SIMD2<Int>(0, 1)
        var backward = SIMD2<Int>(0, 1)
    }

    /// The reference field bits: forward top and bottom, then backward top and bottom, for the
    /// directions the type uses.
    private mutating func readFieldReferences(_ type: BidirectionalType) -> FieldReferences {
        var references = FieldReferences()
        if type == .forward || type == .interpolated {
            let top = reader.read(1)
            references.forward = SIMD2(top, reader.read(1))
        }
        if type == .backward || type == .interpolated {
            let top = reader.read(1)
            references.backward = SIMD2(top, reader.read(1))
        }
        return references
    }

    /// Reads a forward, backward or interpolated macroblock's vectors, frame or field. Nil on a code
    /// error.
    private mutating func readBidirectionalMotion(
        _ type: BidirectionalType,
        fields: FieldReferences?
    ) -> (forward: MacroblockMotion, backward: MacroblockMotion)? {
        var forward = MacroblockMotion()
        var backward = MacroblockMotion()
        if type == .forward || type == .interpolated {
            var predictions = forwardPredictions
            guard let read = readMotion(
                &predictions,
                code: header.forwardCode,
                references: fields?.forward
            ) else { return nil }
            forwardPredictions = predictions
            forward = read
        }
        if type == .backward || type == .interpolated {
            var predictions = backwardPredictions
            guard let read = readMotion(
                &predictions,
                code: header.backwardCode,
                references: fields?.backward
            ) else { return nil }
            backwardPredictions = predictions
            backward = read
        }
        return (forward, backward)
    }

    /// One direction's frame vector, or with `references` its two field vectors, each coded against
    /// its field's prediction with the y halved, which then keeps the vector with its y doubled.
    private mutating func readMotion(
        _ predictions: inout VectorPredictions,
        code: Int,
        references: SIMD2<Int>?
    ) -> MacroblockMotion? {
        guard let references else {
            guard let x = readVector(predictions.x[0], code),
                  let y = readVector(predictions.y[0], code)
            else { return nil }
            predictions = VectorPredictions(x: SIMD2(repeating: x), y: SIMD2(repeating: y))
            return MacroblockMotion(x: SIMD4(x, 0, 0, 0), y: SIMD4(y, 0, 0, 0))
        }
        var motion = MacroblockMotion(shape: .fields, references: references)
        for field in 0..<2 {
            guard let x = readVector(predictions.x[field], code),
                  let y = readVector(predictions.y[field] / 2, code)
            else { return nil }
            motion.x[field] = x
            motion.y[field] = y
            predictions.x[field] = x
            predictions.y[field] = y &* 2
        }
        return motion
    }

    /// Direct mode's two directions, from the delta and the future reference's macroblock in the
    /// same place: field by field when it was field-predicted. Nil on a code error.
    private mutating func directMotion(
        deltaCoded: Bool,
        colocated: UInt8
    ) -> (forward: MacroblockMotion, backward: MacroblockMotion)? {
        var deltaX = 0, deltaY = 0
        if deltaCoded {
            guard let x = readVector(0, 1), let y = readVector(0, 1) else { return nil }
            deltaX = x
            deltaY = y
        }
        let number = macroblock
        let fourVectors = colocated == Mode.inter4V || colocated == 0x15
        let fieldPredicted = buffers.fields[number] & 1 != 0
        if !fourVectors, fieldPredicted {
            return fieldDirectMotion(deltaX: deltaX, deltaY: deltaY)
        }
        let intra = colocated & Mode.intraMask != 0
        // At quarter-pel, direct mode always predicts four 8 × 8 blocks.
        let shape: MacroblockMotion.Shape = fourVectors || quarterPel ? .quarters : .whole
        var forward = MacroblockMotion(shape: shape)
        var backward = MacroblockMotion(shape: shape)
        let vectorsPerRow = columns &* 2
        let base = (column << 1) &+ (row << 1) &* vectorsPerRow
        for block in 0..<4 {
            let at = base &+ (fourVectors ? (block & 1) &+ (block >> 1) &* vectorsPerRow : 0)
            let colocatedX = intra ? 0 : Int(buffers.vectorsX[at])
            let colocatedY = intra ? 0 : Int(buffers.vectorsY[at])
            let x = Self.directVector(
                colocatedX, delta: deltaX, fromPast: timing.fromPast, between: timing.between
            )
            let y = Self.directVector(
                colocatedY, delta: deltaY, fromPast: timing.fromPast, between: timing.between
            )
            forward.x[block] = x.forward
            forward.y[block] = y.forward
            backward.x[block] = x.backward
            backward.y[block] = y.backward
        }
        return (forward, backward)
    }

    /// Field direct mode: each field's vectors scaled by its own distances in fields, forward from
    /// the past reference's field its colocated field read, backward from the future reference's
    /// field of the same parity.
    private func fieldDirectMotion(
        deltaX: Int,
        deltaY: Int
    ) -> (forward: MacroblockMotion, backward: MacroblockMotion) {
        let number = macroblock
        let fields = Int(buffers.fields[number])
        let kept = buffers.fieldVectors + number &* 4
        var forward = MacroblockMotion(shape: .fields)
        var backward = MacroblockMotion(shape: .fields, references: SIMD2(0, 1))
        for field in 0..<2 {
            let reference = (fields >> (1 &+ field)) & 1
            let shift = header.topFieldFirst ? field &- reference : reference &- field
            let fromPast = timing.fieldFromPast &+ shift
            let between = timing.fieldBetween &+ shift
            let x = Self.directVector(
                Int(kept[field &* 2]), delta: deltaX, fromPast: fromPast, between: between
            )
            let y = Self.directVector(
                Int(kept[field &* 2 &+ 1]), delta: deltaY, fromPast: fromPast, between: between
            )
            forward.references[field] = reference
            forward.x[field] = x.forward
            forward.y[field] = y.forward
            backward.x[field] = x.backward
            backward.y[field] = y.backward
        }
        return (forward, backward)
    }

    /// A vector component: its difference added to `predicted`, wrapped into the code's range.
    @inline(__always)
    private mutating func readVector(_ predicted: Int, _ code: Int) -> Int? {
        guard let difference = readVectorDifference(code) else { return nil }
        return Self.wrap(predicted, difference, code: code)
    }

    /// Predicts the macroblock into `prediction`, averaging the two directions when it uses both.
    /// The rounding type is 0, as in every B-plane.
    private func predictBidirectional(
        _ type: BidirectionalType,
        _ forward: MacroblockMotion,
        _ backward: MacroblockMotion
    ) {
        let prediction = buffers.prediction
        switch type {
        case .forward:
            predict(from: reference, forward, roundingType: 0, into: prediction)
        case .backward:
            predict(from: future, backward, roundingType: 0, into: prediction)
        case .interpolated, .direct:
            let second = buffers.backwardPrediction
            predict(from: reference, forward, roundingType: 0, into: prediction)
            predict(from: future, backward, roundingType: 0, into: second)
            for index in 0..<384 {
                let sum = Int(prediction[index]) &+ Int(second[index]) &+ 1
                prediction[index] = UInt8(truncatingIfNeeded: sum >> 1)
            }
        }
    }
}
