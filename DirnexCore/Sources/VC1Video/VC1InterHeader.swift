// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The P-picture header); nothing here is FFmpeg's.

/// A P-picture's own header fields (ST 421 Table 19), after PQUANT's, through TTFRM. TRANSACFRM and
/// TRANSDCTAB follow, read by `VC1PictureHeader`.
struct VC1InterHeader {
    /// MVMODE (Tables 46 and 47), or MVMODE2 (Tables 49 and 50) under intensity compensation.
    enum MotionMode: Equatable {
        case oneVector
        case mixed
        case halfSample
        case halfSampleBilinear
    }

    let mode: MotionMode
    /// MVMODE asked for intensity compensation, which this decoder does not do (PLAN.md §M44 ▸ Slice 5).
    let intensityCompensation: Bool
    /// MVTYPEMB and SKIPMB: in the header (`VC1Buffers.fourVector` and `.skipped`), or a bit in each
    /// macroblock.
    let fourVectorCoding: VC1Bitplane.Coding
    let skipCoding: VC1Bitplane.Coding
    /// MVTAB and CBPTAB: which of the four vector and pattern codes the macroblocks use.
    let vectorCode: Int
    let patternCode: Int
    /// TTFRM's transform type, as TTMB numbers it, when TTMBF says every inter block takes it.
    let frameTransform: Int?
    /// The vector range (Table 75): a component wraps into −range to range − 1, in quarter samples,
    /// and an escaped difference is `kx` and `ky` bits (one fewer in a half-sample mode).
    let rangeX: Int
    let rangeY: Int
    let kx: Int
    let ky: Int

    /// Vectors and their differences are in quarter samples, not halves.
    var quarterSample: Bool {
        mode == .oneVector || mode == .mixed
    }

    /// Reads MVMODE through TTFRM, the bitplanes into `buffers`, given PQUANT and MVRANGE. Nil for
    /// bits no bitplane code holds.
    init?(
        _ reader: inout VC1BitReader,
        sequence: VC1Sequence,
        buffers: VC1Buffers,
        quantizer: Int,
        motionRange: Int
    ) {
        kx = motionRange + 9 + motionRange / 2
        ky = motionRange + 8
        rangeX = 1 << (kx - 1)
        rangeY = 1 << (ky - 1)
        let low = quantizer <= 12
        // MVMODE: the count of 0 bits before a 1, at most 4; 3 is intensity compensation.
        let zeros = reader.readZeros(limit: 4)
        let modes: [MotionMode] = low
            ? [.oneVector, .mixed, .halfSample, .oneVector, .halfSampleBilinear]
            : [.halfSampleBilinear, .oneVector, .halfSample, .oneVector, .mixed]
        if zeros == 3 {
            intensityCompensation = true
            let second: [MotionMode] = low
                ? [.oneVector, .mixed, .halfSample, .halfSampleBilinear]
                : [.halfSampleBilinear, .oneVector, .halfSample, .mixed]
            mode = second[reader.readZeros(limit: 3)]
            reader.skip(12) // LUMSCALE, LUMSHIFT
        } else {
            intensityCompensation = false
            mode = modes[zeros]
        }
        let columns = buffers.columns, rows = buffers.rows
        if mode == .mixed {
            guard let coding = VC1Bitplane.read(
                &reader,
                into: buffers.fourVector,
                columns: columns,
                rows: rows
            )
            else { return nil }
            fourVectorCoding = coding
        } else {
            buffers.fourVector.initialize(repeating: 0, count: columns * rows)
            fourVectorCoding = .header
        }
        guard let coding = VC1Bitplane.read(
            &reader,
            into: buffers.skipped,
            columns: columns,
            rows: rows
        )
        else { return nil }
        skipCoding = coding
        vectorCode = reader.read(2)
        patternCode = reader.read(2)
        // TTMBF and TTFRM (00 8×8, 01 8×4, 10 4×8, 11 4×4); without VSTRANSFORM, 8×8 throughout.
        if !sequence.variableTransform {
            frameTransform = 0
        } else if reader.readBit() {
            frameTransform = [0, 3, 6, 7][reader.read(2)]
        } else {
            frameTransform = nil
        }
    }
}
