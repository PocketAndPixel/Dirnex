// Written from docs/MSMPEG4-VIDEO.md ▸ Slices, ▸ The macroblock in a key picture and ▸ DC, which
// describe FFmpeg's decoder in our own words. Nothing here is translated from FFmpeg's code.

import MPEG4Video

/// Decodes one picture into `frame`. It holds the decoder's buffers as pointers, so a picture's
/// loops run with no reference counting and no exclusivity checks.
struct MSMPEG4PictureDecoder {
    let buffers: MSMPEG4Buffers
    let frame: MSMPEG4Frame
    let header: MSMPEG4PictureHeader
    var reader: VC1BitReader
    let bandRows: Int
    let columns: Int
    /// The DC steps for luma and chroma, and the quantiser's two inverse-quantisation numbers
    /// (▸ Inverse quantisation).
    let lumaStep: Int
    let chromaStep: Int
    let doubled: Int
    let odd: Int
    let lumaSet: VC1CodingSet
    let chromaSet: VC1CodingSet
    let lumaDC: VC1Code
    let chromaDC: VC1Code
    /// Whether a coefficient landed past a block's end (▸ Coefficients).
    var damaged = false
    /// The macroblock being decoded, and whether its row is its band's first.
    var row = 0
    var column = 0
    var bandTop = false

    init(
        buffers: MSMPEG4Buffers,
        frame: MSMPEG4Frame,
        header: MSMPEG4PictureHeader,
        reader: VC1BitReader,
        bandRows: Int
    ) {
        self.buffers = buffers
        self.frame = frame
        self.header = header
        self.reader = reader
        self.bandRows = bandRows
        columns = buffers.columns
        lumaStep = Int(MSMPEG4Tables.lumaDCStep[header.quantiser])
        chromaStep = Int(MSMPEG4Tables.chromaDCStep[header.quantiser])
        doubled = 2 &* header.quantiser
        odd = (header.quantiser &- 1) | 1
        lumaSet = Self.set(header.lumaTable, intra: true)
        chromaSet = Self.set(header.chromaTable, intra: false)
        lumaDC = VC1Codes.dc[2 &* header.dcTable]
        chromaDC = VC1Codes.dc[2 &* header.dcTable &+ 1]
    }

    /// ▸ Coefficients: table 0 is the low-motion set, 1 the high-motion one, 2 the mid-rate one.
    static func set(_ table: Int, intra: Bool) -> VC1CodingSet {
        VC1Codes.sets[[2, 0, 4][table] &+ (intra ? 0 : 1)]
    }

    /// Decodes a key picture's macroblocks. Returns the first macroblock it could not decode, or nil
    /// when all of them were.
    mutating func decodeKeyPicture() -> Int? {
        guard bandRows > 0 else { return 0 }
        for number in 0..<buffers.total {
            moveTo(number)
            guard decodeIntraMacroblock(pattern: nil) else { return number }
        }
        return nil
    }

    mutating func moveTo(_ number: Int) {
        row = number / columns
        column = number &- row &* columns
        bandTop = row % bandRows == 0
    }

    /// An intra macroblock: its pattern read and predicted in a key picture, or `pattern` as a
    /// P-picture's macroblock code gave it (▸ P-pictures ▸ The macroblock). False when it cannot be
    /// decoded.
    mutating func decodeIntraMacroblock(pattern given: Int?) -> Bool {
        var pattern: Int
        if let given {
            pattern = given
        } else {
            let symbol = VC1Codes.intraPattern.read(&reader)
            guard symbol >= 0 else { return false }
            pattern = 0
            for component in 0..<6 {
                var bit = (symbol >> (5 &- component)) & 1
                if component < 4 { bit = predictPattern(component, bit) }
                pattern |= bit << (5 &- component)
            }
        }
        let acPrediction = reader.readBit()
        buffers.intra[row &* columns &+ column] = 1
        for component in 0..<6 {
            let coded = (pattern >> (5 &- component)) & 1 != 0
            guard decodeIntraBlock(component, coded: coded, acPrediction: acPrediction) else {
                return false
            }
        }
        return !reader.isOverrun
    }

    /// ▸ The macroblock in a key picture, step 2: the luma block's bit, exclusive-or'd with the one
    /// predicted from the blocks to the left, above-left and above, kept for the blocks after it.
    private func predictPattern(_ component: Int, _ bit: Int) -> Int {
        let x = 2 &* column &+ (component & 1), y = 2 &* row &+ (component >> 1)
        let stride = 2 &* columns
        func flag(_ x: Int, _ y: Int) -> Int {
            x < 0 || y < 0 ? 0 : Int(buffers.coded[y &* stride &+ x])
        }
        let left = flag(x &- 1, y), aboveLeft = flag(x &- 1, y &- 1), above = flag(x, y &- 1)
        let result = bit ^ (aboveLeft == above ? left : above)
        buffers.coded[y &* stride &+ x] = UInt8(result)
        return result
    }

    /// Where block `component` of this macroblock sits.
    func place(_ component: Int) -> MSMPEG4BlockPlace {
        if component < 4 {
            let x = 2 &* column &+ (component & 1), y = 2 &* row &+ (component >> 1)
            return MSMPEG4BlockPlace(index: y &* 2 &* columns &+ x, x: x, y: y)
        }
        let base = (component == 4 ? 4 : 5) &* buffers.total
        return MSMPEG4BlockPlace(index: base &+ row &* columns &+ column, x: column, y: row)
    }

    /// The block's neighbour `dx`, `dy` blocks away, by its number, or nil when it is outside the
    /// picture or in a macroblock that is not intra in this picture.
    func neighbour(_ component: Int, _ place: MSMPEG4BlockPlace, dx: Int, dy: Int) -> Int? {
        let nx = place.x &+ dx, ny = place.y &+ dy
        guard nx >= 0, ny >= 0 else { return nil }
        if component < 4 {
            guard buffers.intra[(ny >> 1) &* columns &+ (nx >> 1)] != 0 else { return nil }
            return ny &* 2 &* columns &+ nx
        }
        guard buffers.intra[ny &* columns &+ nx] != 0 else { return nil }
        return (component == 4 ? 4 : 5) &* buffers.total &+ ny &* columns &+ nx
    }

    /// ▸ DC ▸ The prediction: the predicted level and whether it came from the left.
    func predictDC(_ component: Int, _ place: MSMPEG4BlockPlace, step: Int) -> (
        level: Int,
        fromLeft: Bool
    ) {
        // At a band's first row, the blocks along the macroblock's top take B and C as absent.
        let topBlock = component >= 4 || component < 2
        let cutAbove = bandTop && topBlock
        func kept(_ dx: Int, _ dy: Int) -> Int {
            if dy < 0, cutAbove { return 1024 }
            guard let index = neighbour(component, place, dx: dx, dy: dy) else { return 1024 }
            return Int(buffers.dc[index])
        }
        let half = step >> 1
        let left = (kept(-1, 0) &+ half) / step
        let aboveLeft = (kept(-1, -1) &+ half) / step
        let above = (kept(0, -1) &+ half) / step
        if abs(left &- aboveLeft) <= abs(aboveLeft &- above) {
            return (above, false)
        }
        return (left, true)
    }
}

/// A block's number in the buffers' run of blocks, and its place in its plane counted in blocks.
struct MSMPEG4BlockPlace {
    let index: Int
    let x: Int
    let y: Int
}
