// Written from docs/MSMPEG4-VIDEO.md ▸ The picture header, which describes FFmpeg's decoder in our
// own words. Nothing here is translated from FFmpeg's code.

/// A picture's header (docs/MSMPEG4-VIDEO.md ▸ The picture header).
struct MSMPEG4PictureHeader {
    enum Kind {
        case key
        case predicted
    }

    let kind: Kind
    let quantiser: Int
    /// A key picture's slice code, 23 or more.
    var sliceCode = 0
    /// The tables, 0 to 2, for intra luma blocks and for chroma and inter blocks: the same one in a
    /// P-picture (▸ Coefficients).
    var lumaTable = 0
    var chromaTable = 0
    let dcTable: Int
    /// A P-picture's skip flag and vector table.
    var skipFlag = false
    var vectorTable = 0

    /// Reads the header, or nil for a kind or a quantiser it refuses.
    init?(_ reader: inout VC1BitReader) {
        switch reader.read(2) {
        case 0: kind = .key
        case 1: kind = .predicted
        default: return nil
        }
        quantiser = reader.read(5)
        guard quantiser > 0 else { return nil }
        if kind == .key {
            sliceCode = reader.read(5)
            guard sliceCode >= 23 else { return nil }
            chromaTable = Self.readTable(&reader)
            lumaTable = Self.readTable(&reader)
            dcTable = reader.read(1)
        } else {
            skipFlag = reader.readBit()
            lumaTable = Self.readTable(&reader)
            chromaTable = lumaTable
            dcTable = reader.read(1)
            vectorTable = reader.read(1)
        }
        guard !reader.isOverrun else { return nil }
    }

    /// The rows of each band (▸ Slices): the rows divided by the slices, rounded down, and 0 when
    /// there are more slices than rows.
    func bandRows(rows: Int) -> Int {
        rows / (sliceCode - 22)
    }

    /// `0` for 0, `10` for 1, `11` for 2.
    private static func readTable(_ reader: inout VC1BitReader) -> Int {
        reader.readBit() ? 1 + reader.read(1) : 0
    }
}
