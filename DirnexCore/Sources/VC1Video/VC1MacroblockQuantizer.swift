// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Macroblock quantizers); nothing here is FFmpeg's.

/// VOPDQUANT (ST 421 §7.1.1.31, Table 24): which of a P-picture's macroblocks may leave PQUANT, and
/// for what.
struct VC1MacroblockQuantizer: Equatable {
    enum Profile: Equatable {
        /// Every macroblock at PQUANT: DQUANT 0, or DQUANTFRM 0.
        case none
        /// The macroblocks on the edges in the mask, 1 left, 2 top, 4 right and 8 bottom, at
        /// ALTPQUANT, and the rest at PQUANT.
        case edges(Int)
        /// Each macroblock's one-bit MQDIFF picks PQUANT or ALTPQUANT (DQBILEVEL 1).
        case bilevel
        /// Each macroblock's MQDIFF, or ABSMQ, gives its quantizer (DQBILEVEL 0).
        case any
    }

    let profile: Profile
    /// ALTPQUANT, 1 to 31, or 0 under a profile that has none.
    let alternate: Int

    static let none = VC1MacroblockQuantizer(profile: .none, alternate: 0)

    /// DQUANT_InFrame: the quantizer may change within the picture, so ESCLVLSZ takes Table 59 at any
    /// PQUANT (§7.1.4.10).
    var varies: Bool {
        profile != .none
    }

    private init(profile: Profile, alternate: Int) {
        self.profile = profile
        self.alternate = alternate
    }

    /// Reads VOPDQUANT under the sequence's DQUANT `mode`, 1 or 2, for PQUANT `quantizer`; nil when
    /// ALTPQUANT falls outside 1 to 31. DQUANT 2 has no DQUANTFRM, and quantizes all four edges at
    /// ALTPQUANT (§7.1.1.31, Case 2).
    init?(_ reader: inout VC1BitReader, mode: Int, quantizer: Int) {
        let profile: Profile
        if mode == 2 {
            profile = .edges(15)
        } else if !reader.readBit() { // DQUANTFRM
            profile = .none
        } else {
            switch reader.read(2) { // DQPROFILE (Table 43)
            case 0: profile = .edges(15)
            case 1: profile = .edges([3, 6, 12, 9][reader.read(2)]) // DQDBEDGE (Table 45)
            case 2: profile = .edges(1 << reader.read(2)) // DQSBEDGE (Table 44)
            default: profile = reader.readBit() ? .bilevel : .any // DQBILEVEL
            }
        }
        guard profile != .none, profile != .any else {
            self.init(profile: profile, alternate: 0)
            return
        }
        let difference = reader.read(3) // PQDIFF, 7 for ABSPQ
        let alternate = difference == 7 ? reader.read(5) : quantizer + difference + 1
        guard (1...31).contains(alternate) else { return nil }
        self.init(profile: profile, alternate: alternate)
    }

    /// The quantizer of the macroblock at `place` in a picture of `rows` macroblock rows, reading MQDIFF
    /// and ABSMQ when the profile has them (§7.1.3.4, Figure 29), for PQUANT `quantizer`. Nil for an
    /// MQUANT outside 1 to 31.
    func macroblock(
        _ reader: inout VC1BitReader,
        quantizer: Int,
        at place: VC1MacroblockPlace,
        rows: Int
    ) -> VC1Step? {
        let row = place.row, column = place.column, columns = place.lumaStride / 2
        switch profile {
        case .none:
            return VC1Step(quantizer: quantizer, derived: false)
        case let .edges(mask):
            let edge = mask & 1 != 0 && column == 0 || mask & 2 != 0 && row == 0
                || mask & 4 != 0 && column == columns - 1 || mask & 8 != 0 && row == rows - 1
            return edge
                ? VC1Step(quantizer: alternate, derived: true)
                : VC1Step(quantizer: quantizer, derived: false)
        case .bilevel:
            return reader.readBit()
                ? VC1Step(quantizer: alternate, derived: true)
                : VC1Step(quantizer: quantizer, derived: false)
        case .any:
            let difference = reader.read(3)
            let value = difference == 7 ? reader.read(5) : quantizer + difference
            guard (1...31).contains(value) else { return nil }
            return VC1Step(quantizer: value, derived: true)
        }
    }
}

/// A macroblock's quantizer: MQUANT, and whether VOPDQUANT's elements gave it (ALTPQUANT, MQDIFF or
/// ABSMQ), which leaves HALFQP out of its step (§8.1.3.8).
struct VC1Step: Equatable {
    let quantizer: Int
    let derived: Bool
}

/// Coefficient scaling (§8.1.3.9): a predictor's DC or AC coefficient quantized at one step, scaled for
/// a block quantized at another.
enum VC1Rescale {
    /// DQScale (Table 74): 2¹⁸ / i, rounded, for i from 1 to 63; index 0 is unused.
    static let dqScale: [Int32] = (0..<64).map { index in
        index == 0 ? 0 : Int32(((1 << 19) + index) / (2 * index))
    }

    /// `value`, quantized at step `step`, for a block at step `current`: unchanged when the steps
    /// agree, else `(value · step · DQScale[current] + 0x20000) >> 18`. A DC takes DCStepSize as its
    /// step, an AC coefficient double_quant − 1.
    @inline(__always)
    static func scale(_ value: Int32, from step: Int32, to current: Int32) -> Int32 {
        guard step != current, value != 0 else { return value }
        let product = Int(value) * Int(step) * Int(dqScale[Int(current)])
        return Int32(truncatingIfNeeded: (product + 0x20000) >> 18)
    }
}
