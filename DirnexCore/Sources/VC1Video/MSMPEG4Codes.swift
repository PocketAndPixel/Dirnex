// Written from docs/MSMPEG4-VIDEO.md ▸ Tables. The numbers are FFmpeg's, in MSMPEG4Tables (NOTICE).

/// MS-MPEG-4 v3's codes beyond VC-1's, built once from `MSMPEG4Tables`.
enum MSMPEG4Codes {
    /// The P-picture macroblock code: bit 6 of the symbol set for an inter macroblock, and the block
    /// pattern in bits 5 to 0 (▸ P-pictures ▸ The macroblock).
    static let interMacroblock = VC1Code(
        codes: MSMPEG4Tables.interMacroblockCodes,
        lengths: MSMPEG4Tables.interMacroblockLengths,
        rootBits: 9
    )

    /// The two vector codes, by the picture's vector table. A symbol is an entry of `vectorValues`.
    static let vectors = [
        VC1Code(
            codes: MSMPEG4Tables.motionVector0Codes,
            lengths: MSMPEG4Tables.motionVector0Lengths,
            rootBits: 9
        ),
        VC1Code(
            codes: MSMPEG4Tables.motionVector1Codes,
            lengths: MSMPEG4Tables.motionVector1Lengths,
            rootBits: 9
        )
    ]

    /// Each vector code's entries: x × 256 + y, both 0 to 63, and 0 the escape (▸ Vectors).
    static let vectorValues = [
        MSMPEG4Tables.motionVector0Symbols,
        MSMPEG4Tables.motionVector1Symbols
    ]
}
