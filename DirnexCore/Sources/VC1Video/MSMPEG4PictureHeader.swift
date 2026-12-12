// Written from docs/MSMPEG4-VIDEO.md ▸ The picture header and ▸ WMV1 ▸ Its header, which describe
// FFmpeg's decoder in our own words. Nothing here is translated from FFmpeg's code.

/// Which of the two codecs a decoder reads: nothing in a picture says (docs/MSMPEG4-VIDEO.md ▸ WMV1).
public enum MSMPEG4Version: Sendable {
    /// Microsoft's MPEG-4 version 3, DivX 3 among its names.
    case v3
    /// Windows Media Video 7.
    case wmv1
}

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
    var dcTable = 0
    /// A P-picture's skip flag and vector table.
    var skipFlag = false
    var vectorTable = 0
    /// A WMV1 key picture's bit rate in KiB a second and flip-flop (▸ WMV1 ▸ Its header).
    var bitRate = 0
    var flipFlop = false
    /// Whether each WMV1 macroblock with coefficients names its own table (▸ WMV1 ▸ Its coefficients).
    var macroblockTables = false
    /// Whether a WMV1 P-picture predicts an intra macroblock's DC from the picture itself
    /// (▸ WMV1 ▸ Its DC).
    var interIntra = false

    /// Reads the header, or nil for a kind or a quantiser it refuses. A WMV1 P-picture needs the latest
    /// key picture's `bitRate`, and the picture's `area`, its width times its height.
    init?(_ reader: inout VC1BitReader, version: MSMPEG4Version, bitRate latest: Int, area: Int) {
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
            if version == .wmv1 {
                reader.skip(5)
                bitRate = reader.read(11)
                flipFlop = reader.readBit()
                macroblockTables = bitRate > 50 && reader.readBit()
            }
            if !macroblockTables {
                chromaTable = Self.readTable(&reader)
                lumaTable = Self.readTable(&reader)
            }
        } else {
            skipFlag = reader.readBit()
            if version == .wmv1 {
                macroblockTables = latest > 50 && reader.readBit()
                interIntra = area < 320 * 240 && latest <= 128
            }
            if !macroblockTables {
                lumaTable = Self.readTable(&reader)
                chromaTable = lumaTable
            }
        }
        dcTable = reader.read(1)
        if kind == .predicted { vectorTable = reader.read(1) }
        guard !reader.isOverrun else { return nil }
    }

    /// The rows of each band (▸ Slices): the rows divided by the slices, rounded down, and 0 when
    /// there are more slices than rows.
    func bandRows(rows: Int) -> Int {
        rows / (sliceCode - 22)
    }

    /// `0` for 0, `10` for 1, `11` for 2.
    static func readTable(_ reader: inout VC1BitReader) -> Int {
        reader.readBit() ? 1 + reader.read(1) : 0
    }
}
