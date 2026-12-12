// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Intra macroblocks and ▸ Inter blocks); nothing
// here is FFmpeg's.

/// What intra and inter blocks share when reading their coefficients (ST 421 §8.1.3): the DC
/// differential and the run-level pairs, and the escape sizes a picture reads once.
struct VC1BlockReader {
    /// The macroblock's quantizer, MQUANT, which sizes the DC differential's extra bits.
    var quantizer: Int
    /// ESCLVLSZ takes Table 59: below PQUANT 8, or wherever the quantizer may change within the
    /// picture (DQUANT_InFrame).
    let conservativeEscapes: Bool
    private let lumaDC: VC1Code
    private let chromaDC: VC1Code
    /// ESCLVLSZ and ESCRUNSZ, read at the picture's first mode-3 escape (§7.1.4.10, 0 until then).
    private var escapeLevelSize = 0
    private var escapeRunSize = 0
    /// A block whose run went past its last coefficient.
    private(set) var damaged = false

    init(quantizer: Int, highMotionDC: Bool, quantizerVaries: Bool = false) {
        self.quantizer = quantizer
        conservativeEscapes = quantizer < 8 || quantizerVaries
        lumaDC = VC1Codes.dc[highMotionDC ? 2 : 0]
        chromaDC = VC1Codes.dc[highMotionDC ? 3 : 1]
    }

    /// The DC differential (§8.1.3.1, Figure 37), or nil for bits no code holds.
    func readDCDifference(_ reader: inout VC1BitReader, luma: Bool) -> Int? {
        var difference = (luma ? lumaDC : chromaDC).read(&reader)
        guard difference > 0 else { return difference == 0 ? 0 : nil }
        if difference == VC1Codes.dcEscape {
            difference = reader.read(quantizer == 1 ? 10 : quantizer == 2 ? 9 : 8)
        } else if quantizer == 1 {
            difference = difference * 4 + reader.read(2) - 3
        } else if quantizer == 2 {
            difference = difference * 2 + reader.read(1) - 1
        }
        return reader.readBit() ? -difference : difference
    }

    // swiftlint:disable function_parameter_count
    /// Reads run-level pairs into `block` along `scan`, from place `start` of `count`, until the last
    /// one (§8.1.3.4, Figure 41, and §8.1.3.5). Levels are written as read, or with `dequantize`
    /// as an inter block's are (§8.3.6.2): times `scale`, then `offset` more away from 0, a level of
    /// 0 counting as positive. A run past the last place ends the block and marks it damaged.
    /// False for bits no code holds.
    mutating func readCoefficients(
        _ reader: inout VC1BitReader,
        _ set: VC1CodingSet,
        scan: UnsafePointer<UInt8>,
        into block: UnsafeMutablePointer<Int32>,
        start: Int,
        count: Int,
        dequantize: VC1Dequantizer? = nil
    ) -> Bool {
        var position = start
        var last = false
        while !last {
            guard let pair = readPair(&reader, set) else { return false }
            last = pair.last
            position += pair.run
            guard position < count else {
                damaged = true
                return true
            }
            if let dequantize {
                block[Int(scan[position])] = dequantize.apply(Int32(pair.level))
            } else {
                block[Int(scan[position])] = Int32(pair.level)
            }
            position += 1
        }
        return true
    }

    // swiftlint:enable function_parameter_count

    /// One run, level and last flag, or nil for bits no code holds.
    private mutating func readPair(_ reader: inout VC1BitReader, _ set: VC1CodingSet) -> RunLevel? {
        let index = set.code.read(&reader)
        guard index >= 0 else { return nil }
        if index != set.escape {
            let entry = Int(set.runLevel[index])
            let level = entry & 0xFF
            return RunLevel(
                run: entry >> 8,
                level: reader.readBit() ? -level : level,
                last: index >= set.firstLast
            )
        }
        // ESCMODE (Table 58): 1b, 01b or 00b.
        switch reader.readZeros(limit: 2) {
        case 0: // Mode 1: the level grows by its delta.
            let index = set.code.read(&reader)
            guard index >= 0, index != set.escape else { return nil }
            let entry = Int(set.runLevel[index])
            let run = entry >> 8, last = index >= set.firstLast
            let level = (entry & 0xFF) + Int((last ? set.lastDeltaLevel : set.deltaLevel)[run])
            return RunLevel(run: run, level: reader.readBit() ? -level : level, last: last)
        case 1: // Mode 2: the run grows by its delta and one.
            let index = set.code.read(&reader)
            guard index >= 0, index != set.escape else { return nil }
            let entry = Int(set.runLevel[index])
            let level = entry & 0xFF, last = index >= set.firstLast
            let run = (entry >> 8) + Int((last ? set.lastDeltaRun : set.deltaRun)[level]) + 1
            return RunLevel(run: run, level: reader.readBit() ? -level : level, last: last)
        default: // Mode 3: last, run and level in fixed-length fields.
            let last = reader.readBit()
            if escapeLevelSize == 0 { readEscapeSizes(&reader) }
            let run = reader.read(escapeRunSize)
            let negative = reader.readBit()
            let level = reader.read(escapeLevelSize)
            return RunLevel(run: run, level: negative ? -level : level, last: last)
        }
    }

    /// ESCLVLSZ (Table 59 below PQUANT 8 or when the quantizer varies, else Table 60) and ESCRUNSZ
    /// (Table 61).
    private mutating func readEscapeSizes(_ reader: inout VC1BitReader) {
        if conservativeEscapes {
            let size = reader.read(3)
            escapeLevelSize = size != 0 ? size : 8 + reader.read(2)
        } else {
            escapeLevelSize = reader.readZeros(limit: 6) + 2
        }
        escapeRunSize = 3 + reader.read(2)
    }

    private struct RunLevel {
        let run: Int
        let level: Int
        let last: Bool
    }
}

/// An inter block's dequantization (§8.3.6.2): double_quant, twice MQUANT plus HALFQP when MQUANT is
/// PQUANT, and MQUANT more away from 0 under the non-uniform quantizer.
struct VC1Dequantizer {
    let scale: Int32
    let offset: Int32

    @inline(__always)
    func apply(_ level: Int32) -> Int32 {
        let value = level &* scale
        return value < 0 ? value &- offset : value &+ offset
    }
}
