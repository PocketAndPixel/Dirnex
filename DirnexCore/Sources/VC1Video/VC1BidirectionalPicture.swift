// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ B-pictures); nothing here is FFmpeg's.

/// One B-picture's macroblock layer (ST 421 Table 30 and §8.4): each macroblock direct, forward,
/// backward or interpolated, skipped or not, or intra, predicted from the anchors before and after it.
/// Its blocks, quantizers and vector differences are a P-picture's (§8.4.5.5 and §8.4.5.15), so it
/// reads them through one whose reference is the forward anchor.
struct VC1BidirectionalPicture {
    /// How a macroblock that is not direct is predicted (BMVTYPE, Table 57).
    enum Prediction {
        case forward
        case backward
        case interpolated
    }

    var picture: VC1PredictedPicture
    /// The forward anchor's planes, the picture's reference, and the backward anchor's.
    let forward: VC1Anchor
    let backward: VC1Anchor
    /// Figure 70's ScaleFactor, in 256ths.
    let scaleFactor: Int32

    init(
        picture: VC1PredictedPicture,
        backward frame: VC1Frame,
        fraction: Int
    ) {
        self.picture = picture
        forward = VC1Anchor(luma: picture.lumaPlane, cb: picture.cbPlane, cr: picture.crPlane)
        backward = VC1Anchor(frame, picture.buffers)
        scaleFactor = VC1PictureHeader.scaleFactor(fraction: fraction)
    }

    /// Decodes every macroblock into the frame. False when the bits ran out or broke a code first, or
    /// when a block was damaged; the macroblocks from a break on average the two anchors.
    mutating func decode(_ reader: inout VC1BitReader) -> Bool {
        let buffers = picture.buffers
        for row in 0..<buffers.rows {
            for column in 0..<buffers.columns {
                let place = VC1MacroblockPlace(row: row, column: column, columns: buffers.columns)
                guard decodeMacroblock(&reader, place), !reader.isOverrun else {
                    averageAnchors(from: place.index)
                    return false
                }
            }
        }
        return !picture.blocks.damaged
    }

    /// One macroblock (Table 30): DIRECTBBIT and SKIPMBBIT when their planes are raw; then a direct
    /// macroblock's residual, or BMV1, which may make it intra, BMVTYPE, BMV2 when interpolated, and
    /// the residual the last of them says follows. A skipped one reads only BMVTYPE, unless direct.
    private mutating func decodeMacroblock(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        let inter = picture.inter, buffers = picture.buffers
        let direct = inter.fourVectorCoding == .raw ? reader.readBit() : buffers.fourVector[
            place.index
        ] != 0
        let skipped = inter.skipCoding == .raw ? reader.readBit() : buffers.skipped[place.index] != 0
        picture.clear(place)
        let implied = directVectors(place)
        if direct {
            store(place, forward: implied.forward, backward: implied.backward)
            compensate(place, forward: implied.forward, backward: implied.backward)
            return skipped || decodeResidual(&reader, place)
        }
        var difference = VC1VectorDifference.zero
        if !skipped {
            guard let read = picture.readDifference(&reader) else { return false }
            if read.intra { return decodeIntra(&reader, place, more: read.more) }
            difference = read
        }
        switch Self.readPrediction(&reader, scaleFactor: scaleFactor) {
        case .forward:
            let vector = add(predict(place, context: 0), difference)
            store(place, forward: vector, backward: implied.backward)
            compensate(place, forward: vector, backward: nil)
        case .backward:
            let vector = add(predict(place, context: 1), difference)
            store(place, forward: implied.forward, backward: vector)
            compensate(place, forward: nil, backward: vector)
        case .interpolated:
            // BMV1 is the backward vector; BMV2, the forward one, follows only when BMV1 says more does.
            let backwardVector = add(predict(place, context: 1), difference)
            var second = VC1VectorDifference.zero
            if difference.more {
                guard let read = picture.readDifference(&reader), !read.intra else { return false }
                second = read
            }
            let forwardVector = add(predict(place, context: 0), second)
            store(place, forward: forwardVector, backward: backwardVector)
            compensate(place, forward: forwardVector, backward: backwardVector)
            difference.more = second.more
        }
        return !difference.more || decodeResidual(&reader, place)
    }

    /// CBPCY, MQDIFF, TTMB unless TTFRM gives the type, and the coded inter blocks. A direct
    /// macroblock reads TTMB even where CBPCY codes no block, as FFmpeg does where the standard is
    /// silent (docs/VC1-VIDEO.md ▸ B-pictures).
    private mutating func decodeResidual(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        let pattern = picture.patternCode.read(&reader)
        guard pattern >= 0, picture.readQuantizer(&reader, place),
              var transform = picture.readTransformChoice(&reader)
        else { return false }
        for block in 0..<6 where pattern >> (5 - block) & 1 != 0 {
            guard picture.decodeInterBlock(&reader, place, block: block, &transform) else { return false }
        }
        return true
    }

    /// An intra macroblock, as in a P-picture (§8.4.5.15): MQDIFF and ACPRED when BMV1 says no more
    /// follows, else ACPRED, CBPCY and MQDIFF; then its blocks. Both its vectors are 0 to its
    /// neighbours.
    private mutating func decodeIntra(
        _ reader: inout VC1BitReader,
        _ place: VC1MacroblockPlace,
        more: Bool
    ) -> Bool {
        store(place, forward: .zero, backward: .zero)
        var acPrediction = false, pattern = 0
        if more {
            acPrediction = reader.readBit()
            pattern = picture.patternCode.read(&reader)
            guard pattern >= 0, picture.readQuantizer(&reader, place) else { return false }
        } else {
            guard picture.readQuantizer(&reader, place) else { return false }
            acPrediction = reader.readBit()
        }
        picture.markIntra(place, blocks: 0x3F)
        for block in 0..<6 {
            let coded = pattern >> (5 - block) & 1 != 0
            guard picture.decodeIntraBlock(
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

    /// BMVTYPE (Table 57): 0b is backward from a fraction of 1/2 on and forward below it, 10b the other
    /// way round, and 11b interpolated.
    static func readPrediction(_ reader: inout VC1BitReader, scaleFactor: Int32) -> Prediction {
        let late = scaleFactor >= 128
        guard reader.readBit() else { return late ? .backward : .forward }
        if reader.readBit() { return .interpolated }
        return late ? .forward : .backward
    }

    /// Gives the macroblocks from `index` on the two anchors averaged, with no residual.
    private func averageAnchors(from index: Int) {
        let buffers = picture.buffers, columns = buffers.columns
        for macroblock in index..<columns * buffers.rows {
            let place = VC1MacroblockPlace(
                row: macroblock / columns,
                column: macroblock % columns,
                columns: columns
            )
            compensate(place, forward: .zero, backward: .zero)
        }
    }
}

/// An anchor's three planes, as motion compensation reads them.
struct VC1Anchor {
    let luma: VC1MotionCompensation.Plane
    let cb: VC1MotionCompensation.Plane
    let cr: VC1MotionCompensation.Plane

    init(
        luma: VC1MotionCompensation.Plane,
        cb: VC1MotionCompensation.Plane,
        cr: VC1MotionCompensation.Plane
    ) {
        self.luma = luma
        self.cb = cb
        self.cr = cr
    }

    init(_ frame: VC1Frame, _ buffers: VC1Buffers) {
        let width = buffers.lumaStride, height = buffers.lumaRows
        luma = .init(samples: frame.luma, stride: width, width: width, height: height)
        cb = .init(samples: frame.cb, stride: width / 2, width: width / 2, height: height / 2)
        cr = .init(samples: frame.cr, stride: width / 2, width: width / 2, height: height / 2)
    }
}
