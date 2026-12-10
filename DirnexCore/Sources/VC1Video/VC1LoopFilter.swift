// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The loop filter); nothing here is FFmpeg's.

/// VC-1's in-loop deblocking filter (ST 421 §8.6).
enum VC1LoopFilter {
    /// Filters one pixel pair across an edge (Figures 82 and 83). `edge` points at P5, the first pixel
    /// after the edge, and `across` steps from one pixel to the next across it, so P4 is at
    /// `-across`. Returns whether the pair was a candidate, which for a segment's third pair decides
    /// whether the other three are filtered.
    @inline(__always)
    private static func filterPair(
        _ edge: UnsafeMutablePointer<UInt8>,
        _ across: Int,
        _ quantizer: Int32
    ) -> Bool {
        let p1 = Int32(edge[-4 &* across]), p2 = Int32(edge[-3 &* across])
        let p3 = Int32(edge[-2 &* across]), p4 = Int32(edge[-across])
        let p5 = Int32(edge[0]), p6 = Int32(edge[across])
        let p7 = Int32(edge[2 &* across]), p8 = Int32(edge[3 &* across])
        let a0 = (2 &* (p3 &- p6) &- 5 &* (p4 &- p5) &+ 4) &>> 3
        let size0 = abs(a0)
        guard size0 < quantizer else { return false }
        let a1 = abs((2 &* (p1 &- p4) &- 5 &* (p2 &- p3) &+ 4) &>> 3)
        let a2 = abs((2 &* (p5 &- p8) &- 5 &* (p6 &- p7) &+ 4) &>> 3)
        let a3 = min(a1, a2)
        guard a3 < size0 else { return false }
        // The move, d = 5·(sign(a0)·a3 − a0) / 8, truncated, which has the sign opposite to a0's.
        let size = (5 &* (size0 &- a3)) &>> 3
        let move = a0 > 0 ? -size : size
        // clip = (P4 − P5) / 2, truncated.
        let clip = (p4 &- p5) / 2
        guard clip != 0 else { return false }
        let kept = clip > 0 ? min(max(move, 0), clip) : max(min(move, 0), clip)
        edge[-across] = UInt8(truncatingIfNeeded: p4 &- kept)
        edge[0] = UInt8(truncatingIfNeeded: p5 &+ kept)
        return true
    }

    /// Filters a four-pixel segment of an edge: the third pair, then the other three if it was a
    /// candidate (Figure 80). `along` steps along the edge.
    @inline(__always)
    private static func filterSegment(
        _ edge: UnsafeMutablePointer<UInt8>,
        across: Int,
        along: Int,
        quantizer: Int32
    ) {
        guard filterPair(edge + 2 &* along, across, quantizer) else { return }
        _ = filterPair(edge, across, quantizer)
        _ = filterPair(edge + along, across, quantizer)
        _ = filterPair(edge + 3 &* along, across, quantizer)
    }

    /// Filters every 8×8 block edge inside a plane of `width` × `height` samples, both multiples of 8,
    /// as an I-picture's are (§8.6.1): every horizontal edge first, then every vertical one. The
    /// plane's own borders are not filtered.
    static func filterIntra(
        _ plane: UnsafeMutablePointer<UInt8>,
        stride: Int,
        width: Int,
        height: Int,
        quantizer: Int
    ) {
        let quantizer = Int32(quantizer)
        var row = 8
        while row < height {
            let line = plane + row &* stride
            var column = 0
            while column < width {
                filterSegment(line + column, across: stride, along: 1, quantizer: quantizer)
                column &+= 4
            }
            row &+= 8
        }
        row = 0
        while row < height {
            let line = plane + row &* stride
            var column = 8
            while column < width {
                filterSegment(line + column, across: 1, along: stride, quantizer: quantizer)
                column &+= 8
            }
            row &+= 4
        }
    }
}

extension VC1LoopFilter {
    // swiftlint:disable function_parameter_count
    /// The P-picture loop filter over one plane of `columns` × `rows` blocks (§8.6.2, docs/VC1-VIDEO.md
    /// ▸ The loop filter in P-pictures). `edges` holds each block's `VC1Edges` facts, and `vectors`
    /// each block's vector, x then y. Every horizontal edge first, block edges before the edges inside
    /// blocks, then every vertical edge the same way.
    static func filterPredicted(
        _ plane: UnsafeMutablePointer<UInt8>,
        stride: Int,
        columns: Int,
        rows: Int,
        edges: UnsafeMutablePointer<UInt8>,
        vectors: UnsafeMutablePointer<Int32>,
        quantizer: Int
    ) {
        let quantizer = Int32(quantizer)
        func whole(_ first: Int, _ second: Int) -> Bool {
            (edges[first] | edges[second]) & VC1Edges.intra != 0
                || vectors[2 &* first] != vectors[2 &* second] || vectors[2 &* first &+ 1] != vectors[
                    2 &* second &+ 1
                ]
        }
        // Between blocks above and below: the left half when either's quarter beside it is coded, and
        // so on, or the whole edge.
        for row in 1..<max(rows, 1) {
            for column in 0..<columns {
                let top = (row &- 1) &* columns &+ column, bottom = top &+ columns
                let edge = plane + (row &* 8 &* stride &+ column &* 8)
                let all = whole(top, bottom)
                if all || (edges[top] & VC1Edges.bottomLeft) | (edges[bottom] & VC1Edges.topLeft) != 0 {
                    filterSegment(edge, across: stride, along: 1, quantizer: quantizer)
                }
                if all || (edges[top] & VC1Edges.bottomRight) | (edges[bottom] & VC1Edges.topRight) != 0 {
                    filterSegment(edge + 4, across: stride, along: 1, quantizer: quantizer)
                }
            }
        }
        for index in 0..<rows &* columns where edges[index] & VC1Edges.horizontalInside != 0 {
            let offset = ((index / columns) &* 8 &+ 4) &* stride &+ (index % columns) &* 8
            let edge = plane + offset
            if edges[index] & (VC1Edges.topLeft | VC1Edges.bottomLeft) != 0 {
                filterSegment(edge, across: stride, along: 1, quantizer: quantizer)
            }
            if edges[index] & (VC1Edges.topRight | VC1Edges.bottomRight) != 0 {
                filterSegment(edge + 4, across: stride, along: 1, quantizer: quantizer)
            }
        }
        // Between blocks to the left and right, then down the middle of blocks.
        for row in 0..<rows {
            for column in 1..<max(columns, 1) {
                let right = row &* columns &+ column, left = right &- 1
                let edge = plane + (row &* 8 &* stride &+ column &* 8)
                let all = whole(left, right)
                if all || (edges[left] & VC1Edges.topRight) | (edges[right] & VC1Edges.topLeft) != 0 {
                    filterSegment(edge, across: 1, along: stride, quantizer: quantizer)
                }
                if all || (edges[left] & VC1Edges.bottomRight) | (edges[right] & VC1Edges.bottomLeft) != 0 {
                    filterSegment(edge + 4 &* stride, across: 1, along: stride, quantizer: quantizer)
                }
            }
        }
        for index in 0..<rows &* columns where edges[index] & VC1Edges.verticalInside != 0 {
            let offset = (index / columns) &* 8 &* stride &+ (index % columns) &* 8 &+ 4
            let edge = plane + offset
            if edges[index] & (VC1Edges.topLeft | VC1Edges.topRight) != 0 {
                filterSegment(edge, across: 1, along: stride, quantizer: quantizer)
            }
            if edges[index] & (VC1Edges.bottomLeft | VC1Edges.bottomRight) != 0 {
                filterSegment(edge + 4 &* stride, across: 1, along: stride, quantizer: quantizer)
            }
        }
    }
    // swiftlint:enable function_parameter_count
}
