// Written from docs/MSMPEG4-VIDEO.md ▸ DC, ▸ Coefficients, ▸ AC prediction, ▸ Inverse
// quantisation and the transform and ▸ WMV1, which describe FFmpeg's decoder in our own words.
// Nothing here is translated from FFmpeg's code.

import MPEG4Video

extension MSMPEG4PictureDecoder {
    /// One intra block: its DC, its AC coefficients when `coded`, its AC prediction, its inverse
    /// quantisation and transform into the picture. False when it cannot be decoded.
    mutating func decodeIntraBlock(_ component: Int, coded: Bool, acPrediction: Bool) -> Bool {
        let chroma = component >= 4
        let step = chroma ? chromaStep : lumaStep
        let place = place(component)
        let symbol = (chroma ? chromaDC : lumaDC).read(&reader)
        guard symbol >= 0 else { return false }
        var difference = symbol
        if symbol == 119 {
            difference = reader.read(8)
            if reader.readBit() { difference = -difference }
        } else if symbol != 0, reader.readBit() {
            difference = -difference
        }
        let prediction = predictDC(component, place, step: step)
        let level = prediction.level &+ difference
        // ▸ WMV1 ▸ Its DC: with inter-intra prediction the limit refuses nothing, and a level below 0
        // is decoded as 0.
        guard level <= 256 &* step || header.interIntra else { return false }
        buffers.dc[place.index] = Int32(truncatingIfNeeded: level &* step)
        let block = buffers.block
        block.update(repeating: 0, count: 64)
        block[0] = Int16(truncatingIfNeeded: header.interIntra ? max(0, level) : level)
        if coded {
            // ▸ AC prediction: from the left the alternate vertical scan, from above the horizontal.
            let scan = acPrediction ? (prediction.fromLeft ? 64 : 128) : 0
            guard readCoefficients(chroma ? chromaSet : lumaSet, intra: true, scan: scan) else {
                return false
            }
        }
        predictAC(component, place, fromLeft: prediction.fromLeft, apply: acPrediction)
        dequantizeIntra(step: step)
        let (target, stride) = destination(component)
        InverseTransform.put(block, buffers.scratch, into: target, stride: stride)
        return true
    }

    /// Where block `component` of this macroblock lies in the picture, and its plane's stride.
    func destination(_ component: Int) -> (UnsafeMutablePointer<UInt8>, Int) {
        if component < 4 {
            let stride = buffers.lumaStride
            let x = column &* 16 &+ (component & 1) &* 8, y = row &* 16 &+ (component >> 1) &* 8
            return (frame.luma + (y &* stride &+ x), stride)
        }
        let stride = buffers.chromaStride
        return ((component == 4 ? frame.cb : frame.cr) + (row &* 8 &* stride &+ column &* 8), stride)
    }

    /// Reads a block's symbols into `buffers.block` through the scan at `scan` in `buffers.scans`: an
    /// intra block's raw levels from place 1, an inter block's dequantised ones from place 0
    /// (▸ Coefficients). False for bits no code holds.
    mutating func readCoefficients(_ set: VC1CodingSet, intra: Bool, scan: Int) -> Bool {
        let block = buffers.block
        var place = intra ? 0 : -1
        while true {
            guard let event = readEvent(set, intra: intra) else { return false }
            place &+= event.run &+ 1
            // ▸ Coefficients ▸ Past the end: a last symbol past 63, any other on 63 or past it.
            if place > (event.last ? 63 : 62) {
                damaged = true
                return true
            }
            let position = Int(buffers.scans[scan &+ place])
            block[position] = Int16(
                truncatingIfNeeded: intra ? event.level : dequantizeInter(event.level)
            )
            if event.last { return true }
        }
    }

    /// One symbol. Nil for bits no code holds, or an escape where a second symbol should be.
    private mutating func readEvent(_ set: VC1CodingSet, intra: Bool) -> MSMPEG4Event? {
        let index = set.code.read(&reader)
        guard index >= 0 else { return nil }
        if index != set.escape {
            let entry = Int(set.runLevel[index])
            let level = entry & 0xFF
            return MSMPEG4Event(
                run: entry >> 8,
                level: reader.readBit() ? -level : level,
                last: index >= set.firstLast
            )
        }
        if reader.readBit() {
            // `1`: the level grows by the largest its run has in the set.
            let second = set.code.read(&reader)
            guard second >= 0, second != set.escape else { return nil }
            let entry = Int(set.runLevel[second])
            let run = entry >> 8, last = second >= set.firstLast
            let level = (entry & 0xFF) &+ Int((last ? set.lastDeltaLevel : set.deltaLevel)[run])
            return MSMPEG4Event(run: run, level: reader.readBit() ? -level : level, last: last)
        }
        if reader.readBit() {
            // `01`: the run grows by the largest its level has in the set, and by one more in an
            // inter block or in WMV1.
            let second = set.code.read(&reader)
            guard second >= 0, second != set.escape else { return nil }
            let entry = Int(set.runLevel[second])
            let level = entry & 0xFF, last = second >= set.firstLast
            let more = intra && !wmv1 ? 0 : 1
            let run = (entry >> 8) &+ Int((last ? set.lastDeltaRun : set.deltaRun)[level]) &+ more
            return MSMPEG4Event(run: run, level: reader.readBit() ? -level : level, last: last)
        }
        if wmv1 { return readFixedEscape() }
        // `00`: a last bit, a 6-bit run and an 8-bit level in two's complement.
        let last = reader.readBit()
        let run = reader.read(6)
        let raw = reader.read(8)
        return MSMPEG4Event(run: run, level: raw >= 128 ? raw &- 256 : raw, last: last)
    }

    /// ▸ Inverse quantisation: an inter level, a zero one taken as negative.
    @inline(__always)
    func dequantizeInter(_ level: Int) -> Int {
        level > 0 ? level &* doubled &+ odd : level &* doubled &- odd
    }

    /// ▸ AC prediction: adds the neighbour's first column or row when `apply`, then keeps the block's
    /// own.
    private func predictAC(_ component: Int, _ place: MSMPEG4BlockPlace, fromLeft: Bool, apply: Bool) {
        let block = buffers.block
        if apply {
            if fromLeft {
                if let left = neighbour(component, place, dx: -1, dy: 0) {
                    let kept = buffers.ac + left &* 14
                    for offset in 1..<8 {
                        block[offset &* 8] = block[offset &* 8] &+ kept[offset &- 1]
                    }
                }
            } else if !cutAbove(component), let above = neighbour(component, place, dx: 0, dy: -1) {
                let kept = buffers.ac + (above &* 14 &+ 7)
                for offset in 1..<8 {
                    block[offset] = block[offset] &+ kept[offset &- 1]
                }
            }
        }
        let own = buffers.ac + place.index &* 14
        for offset in 1..<8 {
            own[offset &- 1] = block[offset &* 8]
            own[offset &+ 6] = block[offset]
        }
    }

    /// ▸ Inverse quantisation: the DC times its step, each nonzero AC level `2QL ± A`.
    private func dequantizeIntra(step: Int) {
        let block = buffers.block
        block[0] = Int16(truncatingIfNeeded: Int(block[0]) &* step)
        for position in 1..<64 {
            let level = Int(block[position])
            guard level != 0 else { continue }
            block[position] = Int16(truncatingIfNeeded: dequantizeInter(level))
        }
    }
}

/// One symbol of a block: the zeros before its coefficient, its signed level, and whether it is the
/// block's last.
struct MSMPEG4Event {
    let run: Int
    let level: Int
    let last: Bool
}
