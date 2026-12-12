// Written from docs/MSMPEG4-VIDEO.md ▸ WMV1, which describes FFmpeg's decoder in our own words.
// Nothing here is translated from FFmpeg's code.

extension MSMPEG4PictureDecoder {
    /// ▸ WMV1 ▸ Its DC ▸ Inter-intra prediction, for every block but 3, which chooses as any block
    /// does: block 1 from the left and block 2 from above, and block 0 and the chroma blocks from the
    /// samples beside them, the way the macroblock's direction says.
    func predictInterIntraDC(_ component: Int, _ place: MSMPEG4BlockPlace, step: Int) -> (
        level: Int,
        fromLeft: Bool
    ) {
        let half = step >> 1
        func kept(_ dx: Int, _ dy: Int) -> Int {
            guard let index = neighbour(component, place, dx: dx, dy: dy) else { return 1024 }
            return (Int(buffers.dc[index]) &+ half) / step
        }
        switch component {
        case 1: return (kept(-1, 0), true)
        case 2: return (kept(0, -1), false)
        default: break
        }
        let fromLeft = switch direction {
        case 0: true
        case 1: component != 0
        case 2: component == 0
        default: false
        }
        let (target, stride) = destination(component)
        if fromLeft {
            return (column == 0 ? (1024 &+ half) / step : mean(target - 8, stride, step), true)
        }
        return (row == 0 ? (1024 &+ half) / step : mean(target - 8 &* stride, stride, step), false)
    }

    /// The 8 × 8 samples at `samples`, summed with four times `step` added, over eight times `step`.
    private func mean(_ samples: UnsafeMutablePointer<UInt8>, _ stride: Int, _ step: Int) -> Int {
        var sum = 0
        for line in 0..<8 {
            let start = samples + line &* stride
            for offset in 0..<8 {
                sum &+= Int(start[offset])
            }
        }
        return (sum &+ 4 &* step) / (8 &* step)
    }

    /// ▸ WMV1 ▸ Its coefficients ▸ The `00` escape, after its two bits: a last bit, the picture's two
    /// lengths at its first, then the run, the sign and the level's magnitude.
    mutating func readFixedEscape() -> MSMPEG4Event {
        let last = reader.readBit()
        if escapeLevelBits == 0 {
            if header.quantiser < 8 {
                escapeLevelBits = reader.read(3)
                if escapeLevelBits == 0 { escapeLevelBits = 8 &+ reader.read(1) }
            } else {
                escapeLevelBits = 2
                while escapeLevelBits < 8, !reader.readBit() {
                    escapeLevelBits &+= 1
                }
            }
            escapeRunBits = reader.read(2) &+ 3
        }
        let run = reader.read(escapeRunBits)
        let negative = reader.readBit()
        let magnitude = reader.read(escapeLevelBits)
        return MSMPEG4Event(run: run, level: negative ? -magnitude : magnitude, last: last)
    }
}
