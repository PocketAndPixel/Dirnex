// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The picture header); nothing here is FFmpeg's.

/// A simple- or main-profile picture header (ST 421 §7.1.1, Tables 16, 17, 19 and 21), for an I-, P-,
/// B- or BI-picture.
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
    /// A B-picture's BFRACTION (Table 40), 1 to 21 in the table's order; 0 for any other picture.
    let fraction: Int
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
    /// A P- or B-picture's own fields.
    let inter: VC1InterHeader?

    /// Reads the header, leaving `reader` at the first macroblock, or nil for a reserved value or bits
    /// no code holds. A P- or B-picture's bitplanes go into `buffers`.
    init?(_ reader: inout VC1BitReader, sequence: VC1Sequence, buffers: VC1Buffers) {
        guard let start = VC1PictureHeader.readStart(&reader, sequence: sequence) else { return nil }
        kind = start.kind
        fraction = start.fraction
        rangeReduced = start.rangeReduced
        let predicts = kind == .predicted || kind == .bidirectional
        if !predicts { reader.skip(7) } // BF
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
        if sequence.multiresolution, kind != .bidirectional { reader.skip(2) } // RESPIC
        if predicts {
            guard let inter = VC1InterHeader(
                &reader, sequence: sequence, buffers: buffers, quantizer: quantizer,
                motionRange: motionRange, bidirectional: kind == .bidirectional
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

    /// The picture's type, read from a copy of `reader`, or nil for the reserved BFRACTION: what sets
    /// RND (§8.3.7), whether or not the rest of the header reads.
    static func kind(of reader: VC1BitReader, sequence: VC1Sequence) -> Kind? {
        var copy = reader
        return readStart(&copy, sequence: sequence)?.kind
    }

    /// What INTERPFRM through BFRACTION give: the type, BFRACTION's index and RANGEREDFRM.
    private struct Start {
        let kind: Kind
        let fraction: Int
        let rangeReduced: Bool
    }

    private static func readStart(_ reader: inout VC1BitReader, sequence: VC1Sequence) -> Start? {
        if sequence.frameInterpolation { reader.skip(1) } // INTERPFRM
        reader.skip(2) // FRMCNT
        let rangeReduced = sequence.rangeReduction ? reader.readBit() : false // RANGEREDFRM
        // PTYPE (Tables 33 and 34).
        if reader.readBit() { return Start(kind: .predicted, fraction: 0, rangeReduced: rangeReduced) }
        if sequence.maximumBFrames == 0 || reader.readBit() {
            return Start(kind: .intra, fraction: 0, rangeReduced: rangeReduced)
        }
        guard let fraction = readFraction(&reader) else { return nil }
        let kind: Kind = fraction == 0 ? .bidirectionalIntra : .bidirectional
        return Start(kind: kind, fraction: fraction, rangeReduced: rangeReduced)
    }

    /// Figure 70's ScaleFactor for BFRACTION's index: its numerator times the inverse of its
    /// denominator, 256 / 1, 128 / 2, 85, 64, 51, 43, 37 and 32 / 8.
    static func scaleFactor(fraction: Int) -> Int32 {
        let numerators = [1, 1, 2, 1, 3, 1, 2, 3, 4, 1, 5, 1, 2, 3, 4, 5, 6, 1, 3, 5, 7]
        let denominators = [2, 3, 3, 4, 4, 5, 5, 5, 5, 6, 6, 7, 7, 7, 7, 7, 7, 8, 8, 8, 8]
        let inverse: [Int32] = [256, 128, 85, 64, 51, 43, 37, 32]
        return Int32(numerators[fraction - 1]) * inverse[denominators[fraction - 1] - 1]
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
