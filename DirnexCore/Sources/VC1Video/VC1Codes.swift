// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); the numbers behind it are FFmpeg's, in
// VC1Tables (NOTICE).

/// The decoder's fixed tables (docs/VC1-VIDEO.md ▸ Tables), numbers taken from FFmpeg by
/// `scripts/generate_vc1_tables.py` into `VC1Tables.swift` and `VC1CoefficientCodes0`–`1` (NOTICE).
enum VC1Tables {}

/// One AC coding set's tables, as `scripts/generate_vc1_tables.py` groups them (▸ Tables).
struct VC1CodingSetTables {
    let codes: [UInt32]
    let lengths: [UInt8]
    let runLevel: [UInt16]
    let firstLast: Int
    let deltaLevel: [UInt8]
    let lastDeltaLevel: [UInt8]
    let deltaRun: [UInt8]
    let lastDeltaRun: [UInt8]
}

/// One AC coding set (ST 421 §8.1.3.4): its code and the tables and constants an index is read with.
/// Built once and never freed.
final class VC1CodingSet: @unchecked Sendable {
    let code: VC1Code
    /// Each index's `run << 8 | level`.
    let runLevel: UnsafeMutablePointer<UInt16>
    /// StartIndexOfLast and EscapeIndex.
    let firstLast: Int
    let escape: Int
    /// The not-last and last delta level tables, indexed by run, and the delta run tables, indexed by
    /// level, each read past its end as 0.
    let deltaLevel: UnsafeMutablePointer<UInt8>
    let lastDeltaLevel: UnsafeMutablePointer<UInt8>
    let deltaRun: UnsafeMutablePointer<UInt8>
    let lastDeltaRun: UnsafeMutablePointer<UInt8>

    init(_ tables: VC1CodingSetTables) {
        code = VC1Code(codes: tables.codes, lengths: tables.lengths, rootBits: 9)
        runLevel = VC1CodingSet.copy(tables.runLevel, count: tables.runLevel.count)
        firstLast = tables.firstLast
        escape = tables.codes.count - 1
        // A run reaches 63 and a level far past the tables, so each is padded to 256 entries.
        deltaLevel = VC1CodingSet.copy(tables.deltaLevel, count: 256)
        lastDeltaLevel = VC1CodingSet.copy(tables.lastDeltaLevel, count: 256)
        deltaRun = VC1CodingSet.copy(tables.deltaRun, count: 256)
        lastDeltaRun = VC1CodingSet.copy(tables.lastDeltaRun, count: 256)
    }

    private static func copy<Value: FixedWidthInteger>(
        _ values: [Value],
        count: Int
    ) -> UnsafeMutablePointer<Value> {
        let pointer = UnsafeMutablePointer<Value>.allocate(capacity: count)
        pointer.initialize(repeating: 0, count: count)
        pointer.update(from: values, count: min(values.count, count))
        return pointer
    }
}

/// The codes, each built once.
enum VC1Codes {
    static let intraPattern = VC1Code(
        codes: VC1Tables.intraPatternCodes,
        lengths: VC1Tables.intraPatternLengths,
        rootBits: 9
    )

    /// The DC differential's escape: its last index in all four DC codes.
    static let dcEscape = 119

    /// Low-motion luma and chroma, then high-motion luma and chroma (Tables 173 to 176).
    static let dc: [VC1Code] = [
        (VC1Tables.lowMotionLumaDCCodes, VC1Tables.lowMotionLumaDCLengths),
        (VC1Tables.lowMotionChromaDCCodes, VC1Tables.lowMotionChromaDCLengths),
        (VC1Tables.highMotionLumaDCCodes, VC1Tables.highMotionLumaDCLengths),
        (VC1Tables.highMotionChromaDCCodes, VC1Tables.highMotionChromaDCLengths)
    ].map { VC1Code(codes: $0.0, lengths: $0.1, rootBits: 9) }

    /// The eight AC coding sets, in FFmpeg's order: high motion, low motion, mid rate and high rate,
    /// each intra then inter.
    static let sets: [VC1CodingSet] = [
        VC1Tables.highMotionIntra, VC1Tables.highMotionInter, VC1Tables.lowMotionIntra,
        VC1Tables.lowMotionInter, VC1Tables.midRateIntra, VC1Tables.midRateInter,
        VC1Tables.highRateIntra, VC1Tables.highRateInter
    ].map(VC1CodingSet.init)

    /// The set for a block (Tables 71 and 72): `index` from TRANSACFRM2 for luma or TRANSACFRM for
    /// chroma, 0 meaning high rate up to PQINDEX 8 and low motion above it.
    static func set(index: Int, intra: Bool, quantizerIndex: Int) -> VC1CodingSet {
        let family = [quantizerIndex <= 8 ? 3 : 1, 0, 2][index]
        return sets[2 * family + (intra ? 0 : 1)]
    }
}
