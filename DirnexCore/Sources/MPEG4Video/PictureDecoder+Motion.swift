// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, mb_motion_comp.cpp's MBMotionComp and
// SkippedMBMotionComp, get_pred_adv_b_add.cpp's GetPredAdvancedBy0x0 to 1x1 and
// get_pred_outside.cpp's GetPredOutside (frameworks/av, media/module/codecs/m4v_h263/dec, tag
// android-16.0.0_r1), and changed: the four half-pel cases are one loop over bytes rather than
// four over packed words, a block past the edge reads each sample at its clamped position rather
// than from a padded copy, which gives the same samples, and a block can be 8 × 4 and read one field
// of the plane, clamped among the plane's rows (docs/MPEG4-VIDEO.md ▸ Interlacing ▸ Field
// prediction). MBMotionComp's choice of vectors is now `predict(from:_:roundingType:into:)`.

extension PictureDecoder {
    /// One vector's chroma vector: half the luma one, any fraction rounded to a half-pel.
    @inline(__always)
    static func chromaVector(_ vector: Int) -> Int {
        vector & 3 == 0 ? vector >> 1 : (vector >> 1) | 1
    }

    /// Four vectors' chroma vector, from their sum.
    static func chromaVector(sum: Int) -> Int {
        let magnitude = abs(sum)
        let rounded = Int(sixteenthRounding[magnitude & 15]) &+ ((magnitude >> 4) << 1)
        return sum < 0 ? -rounded : rounded
    }

    /// `roundtab16`: a sum of four vectors' sixteenths, rounded to a chroma half-pel.
    private static let sixteenthRounding: [UInt8] = [0, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2]

    /// Copies a skipped macroblock from the reference picture.
    mutating func copySkippedMacroblock() {
        let left = column << 4
        let top = row << 4
        for line in 0..<16 {
            let at = (top &+ line) &* width &+ left
            (current.luma + at).update(from: reference.luma + at, count: 16)
        }
        let chromaWidth = width >> 1
        for line in 0..<8 {
            let at = ((top >> 1) &+ line) &* chromaWidth &+ (left >> 1)
            (current.cb + at).update(from: reference.cb + at, count: 8)
            (current.cr + at).update(from: reference.cr + at, count: 8)
        }
    }

    // swiftlint:disable function_parameter_count
    /// An 8 × `rows` half-pel prediction at `(x, y)` in half-pels: `(a + b + rounding) >> 1` across
    /// one half step and `(a + b + c + d + rounding + 1) >> 2` across two, where `rounding` is
    /// `1 - vop_rounding_type`. With `field` 0 or 1 it reads that field of the plane, the plane's
    /// rows `2r + field`, as a plane of half the height. A block reaching past the edge repeats the
    /// edge samples, a field's past the top or bottom the plane's first or last row.
    static func predictBlock(
        _ plane: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        field: Int = -1,
        x: Int,
        y: Int,
        rows: Int = 8,
        rounding: Int,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        // swiftlint:enable function_parameter_count
        let halfX = x & 1, halfY = y & 1
        let startX = x >> 1, startY = y >> 1
        let framed = field < 0
        let viewRows = framed ? height : height >> 1
        let inside = startX >= 0 && startX &+ 8 &+ halfX <= width
            && startY >= 0 && startY &+ rows &+ halfY <= viewRows
        if inside {
            let step = framed ? width : width << 1
            let source = plane + ((framed ? 0 : field &* width) &+ startY &* step &+ startX)
            interpolate(
                source,
                stride: step,
                halfX: halfX,
                halfY: halfY,
                rounding: rounding,
                rows: rows,
                into: target,
                targetStride: stride
            )
            return
        }
        // The nine columns and `rows + 1` rows the block reads, each clamped into the plane.
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 81) { buffer in
            let edge = buffer.baseAddress!
            for row in 0...rows {
                let planeRow = framed ? startY &+ row : ((startY &+ row) << 1) &+ field
                let source = plane + min(max(planeRow, 0), height &- 1) &* width
                for column in 0..<9 {
                    edge[row &* 9 &+ column] = source[min(max(startX &+ column, 0), width &- 1)]
                }
            }
            interpolate(
                edge,
                stride: 9,
                halfX: halfX,
                halfY: halfY,
                rounding: rounding,
                rows: rows,
                into: target,
                targetStride: stride
            )
        }
    }

    @inline(__always)
    // swiftlint:disable:next function_parameter_count
    private static func interpolate(
        _ source: UnsafePointer<UInt8>,
        stride: Int,
        halfX: Int,
        halfY: Int,
        rounding: Int,
        rows: Int,
        into target: UnsafeMutablePointer<UInt8>,
        targetStride: Int
    ) {
        let right = halfX, below = halfY &* stride
        for row in 0..<rows {
            let line = source + row &* stride
            let out = target + row &* targetStride
            switch (halfX, halfY) {
            case (0, 0):
                out.update(from: line, count: 8)
            case (1, 1):
                for column in 0..<8 {
                    let sum = Int(line[column]) &+ Int(line[column &+ 1])
                        &+ Int(line[column &+ stride]) &+ Int(line[column &+ stride &+ 1])
                    out[column] = UInt8(truncatingIfNeeded: (sum &+ rounding &+ 1) >> 2)
                }
            default:
                for column in 0..<8 {
                    let sum = Int(line[column]) &+ Int(line[column &+ right &+ below])
                    out[column] = UInt8(truncatingIfNeeded: (sum &+ rounding) >> 1)
                }
            }
        }
    }
}
