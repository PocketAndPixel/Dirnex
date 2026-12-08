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
// four over packed words, and a block past the edge reads each sample at its clamped position
// rather than from a padded copy, which gives the same samples.

extension PictureDecoder {
    /// Predicts the macroblock from the reference picture. A block with coefficients is predicted
    /// into the prediction buffer for its residual; one without goes straight into the picture.
    mutating func predictMacroblock(mode: UInt8, codedBlocks: Int) {
        let rounding = 1 &- header.roundingType
        let left = column << 4
        let top = row << 4
        let vectorsPerRow = columns &* 2
        let index = (column << 1) &+ (row << 1) &* vectorsPerRow
        let vectorsX = buffers.vectorsX
        let vectorsY = buffers.vectorsY
        let prediction = buffers.prediction
        let oneVector = mode & Mode.oneVectorMask != 0
        var sumX = 0, sumY = 0
        for block in 0..<4 {
            let at = index &+ (oneVector ? 0 : (block & 1) &+ (block >> 1) &* vectorsPerRow)
            let vectorX = Int(vectorsX[at]), vectorY = Int(vectorsY[at])
            sumX &+= vectorX
            sumY &+= vectorY
            let blockLeft = left &+ (block & 1) &* 8
            let blockTop = top &+ (block >> 1) &* 8
            let coded = (codedBlocks >> (5 &- block)) & 1 != 0
            let target = coded
                ? prediction + ((block >> 1) &* 128 &+ (block & 1) &* 8)
                : current.luma + (blockTop &* width &+ blockLeft)
            Self.predictBlock(
                reference.luma, width: width, height: height,
                x: (blockLeft << 1) &+ vectorX, y: (blockTop << 1) &+ vectorY,
                rounding: rounding, into: target, stride: coded ? 16 : width
            )
        }
        let chromaX = oneVector ? Self.chromaVector(sumX >> 2) : Self.chromaVector(sum: sumX)
        let chromaY = oneVector ? Self.chromaVector(sumY >> 2) : Self.chromaVector(sum: sumY)
        let chromaWidth = width >> 1
        let offset = (top >> 1) &* chromaWidth &+ (left >> 1)
        for plane in 0..<2 {
            let coded = (codedBlocks >> (1 &- plane)) & 1 != 0
            let chromaPrediction = prediction + (256 &+ plane &* 8)
            let chromaPlane = plane == 0 ? current.cb : current.cr
            let target = coded ? chromaPrediction : chromaPlane + offset
            Self.predictBlock(
                plane == 0 ? reference.cb : reference.cr, width: chromaWidth, height: height >> 1,
                x: left &+ chromaX, y: top &+ chromaY,
                rounding: rounding, into: target, stride: coded ? 16 : chromaWidth
            )
        }
    }

    /// One vector's chroma vector: half the luma one, any fraction rounded to a half-pel.
    @inline(__always)
    private static func chromaVector(_ vector: Int) -> Int {
        vector & 3 == 0 ? vector >> 1 : (vector >> 1) | 1
    }

    /// Four vectors' chroma vector, from their sum.
    private static func chromaVector(sum: Int) -> Int {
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
    /// An 8×8 half-pel prediction at `(x, y)` in half-pels: `(a + b + rounding) >> 1` across one
    /// half step and `(a + b + c + d + rounding + 1) >> 2` across two, where `rounding` is
    /// `1 - vop_rounding_type`. A block reaching past the edge repeats the edge samples.
    static func predictBlock(
        _ plane: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        x: Int,
        y: Int,
        rounding: Int,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        // swiftlint:enable function_parameter_count
        let halfX = x & 1, halfY = y & 1
        let inside = x >= 0 && x <= (width << 1) &- 16 && y >= 0 && y <= (height << 1) &- 16
        if inside {
            let source = plane + ((y >> 1) &* width &+ (x >> 1))
            interpolate(
                source,
                stride: width,
                halfX: halfX,
                halfY: halfY,
                rounding: rounding,
                into: target,
                targetStride: stride
            )
            return
        }
        // The nine by nine samples the block reads, each clamped into the plane.
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 81) { buffer in
            let edge = buffer.baseAddress!
            let startX = x >> 1, startY = y >> 1
            for row in 0..<9 {
                let source = plane + min(max(startY &+ row, 0), height &- 1) &* width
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
        into target: UnsafeMutablePointer<UInt8>,
        targetStride: Int
    ) {
        let right = halfX, below = halfY &* stride
        for row in 0..<8 {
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
