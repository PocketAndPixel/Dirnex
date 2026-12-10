// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The picture header); nothing here is FFmpeg's.

/// A simple- or main-profile picture header (ST 421 §7.1.1, Tables 16, 17 and 19), for an I-, BI- or
/// P-picture. The header of a B-picture is read only as far as its type.
struct VC1PictureHeader {
    enum Kind: Equatable {
        case intra
        case predicted
        case bidirectional
        /// A B-picture whose BFRACTION reads 1111111b (§7.1.1.14): coded as an I-picture, and no
        /// reference.
        case bidirectionalIntra
    }

    let kind: Kind
    /// PQUANT, 1 to 31.
    let quantizer: Int
    /// PQINDEX, which picks the coding sets (Tables 71 and 72).
    let quantizerIndex: Int
    /// HALFQP: the step is PQUANT and a half.
    let halfStep: Bool
    /// RANGEREDFRM (§7.1.1.3): the picture is coded at half its range, and shown scaled up.
    let rangeReduced: Bool
    let uniform: Bool
    /// TRANSACFRM2, the coding set index for luma, and TRANSACFRM, for chroma: 0 to 2. A P-picture
    /// has TRANSACFRM alone, for both.
    let lumaCodingSet: Int
    let chromaCodingSet: Int
    /// TRANSDCTAB: the high-motion DC tables rather than the low-motion ones.
    let highMotionDC: Bool
    /// A P-picture's own fields.
    let inter: VC1InterHeader?

    /// Reads the header, leaving `reader` at the first macroblock, or nil for a reserved value or bits
    /// no code holds. A P-picture's bitplanes go into `buffers`.
    init?(_ reader: inout VC1BitReader, sequence: VC1Sequence, buffers: VC1Buffers) {
        if sequence.frameInterpolation { reader.skip(1) } // INTERPFRM
        reader.skip(2) // FRMCNT
        rangeReduced = sequence.rangeReduction ? reader.readBit() : false // RANGEREDFRM
        // PTYPE (Tables 33 and 34).
        if reader.readBit() {
            kind = .predicted
        } else if sequence.maximumBFrames == 0 || reader.readBit() {
            kind = .intra
        } else {
            guard let fraction = VC1PictureHeader.readFraction(&reader) else { return nil }
            kind = fraction == 0 ? .bidirectionalIntra : .bidirectional
        }
        guard kind != .bidirectional else {
            quantizer = 0
            quantizerIndex = 0
            halfStep = false
            uniform = true
            lumaCodingSet = 0
            chromaCodingSet = 0
            highMotionDC = false
            inter = nil
            return
        }
        if kind != .predicted { reader.skip(7) } // BF
        let index = reader.read(5) // PQINDEX
        guard index > 0 else { return nil }
        quantizerIndex = index
        quantizer = sequence.quantizer == .implicit ? Int(VC1Tables.implicitQuantizer[index]) : index
        halfStep = index <= 8 ? reader.readBit() : false
        switch sequence.quantizer {
        case .implicit: uniform = index <= 8
        case .explicit: uniform = reader.readBit() // PQUANTIZER
        case .nonUniform: uniform = false
        case .uniform: uniform = true
        }
        let motionRange = sequence.extendedMotionVectors ? reader.readOnes(limit: 3) : 0 // MVRANGE
        if sequence.multiresolution { reader.skip(2) } // RESPIC
        if kind == .predicted {
            guard let inter = VC1InterHeader(
                &reader, sequence: sequence, buffers: buffers, quantizer: quantizer,
                motionRange: motionRange
            ) else { return nil }
            self.inter = inter
            chromaCodingSet = VC1PictureHeader.readCodingSet(&reader) // TRANSACFRM
            lumaCodingSet = chromaCodingSet
        } else {
            inter = nil
            chromaCodingSet = VC1PictureHeader.readCodingSet(&reader) // TRANSACFRM
            lumaCodingSet = VC1PictureHeader.readCodingSet(&reader) // TRANSACFRM2
        }
        highMotionDC = reader.readBit() // TRANSDCTAB
    }

    /// Table 39: 0b, 10b or 11b.
    private static func readCodingSet(_ reader: inout VC1BitReader) -> Int {
        reader.readBit() ? 1 + reader.read(1) : 0
    }

    /// BFRACTION (Table 40) as an index into its fractions, 0 for the 1111111b that marks a BI-picture,
    /// or nil for the reserved 1111110b.
    private static func readFraction(_ reader: inout VC1BitReader) -> Int? {
        let short = reader.read(3)
        guard short == 7 else { return short + 1 }
        let long = reader.read(4)
        if long == 15 { return 0 }
        if long == 14 { return nil }
        return 8 + long
    }
}
