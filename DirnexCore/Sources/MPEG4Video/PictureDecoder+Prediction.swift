// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, dcac_prediction.cpp's doDCACPrediction
// (frameworks/av, media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: its
// position tables are computed, and the choice of neighbours is a function of its own.

/// The DC values beside a block, from `doDCACPrediction`'s blocks A, B and C.
private struct Neighbours {
    var left = 1024
    var aboveLeft = 1024
    var above = 1024
    var hasLeft = false
    var hasAbove = false
}

extension PictureDecoder {
    /// Predicts an intra block's DC, and its first row or column when `ac_pred_flag` is set,
    /// from the neighbour whose gradient is smaller. Returns 1 when it predicted from above.
    mutating func predictIntraBlock(_ component: Int, _ block: UnsafeMutablePointer<Int16>) -> Int {
        let number = macroblock
        if component == 0 {
            if column > 0, buffers.modes[number &- 1] & Mode.intraMask == 0 {
                buffers.acColumns.update(repeating: 0, count: 32)
            }
            if row > 0, buffers.modes[number &- columns] & Mode.intraMask == 0 {
                (buffers.acRows + column &* 32).update(repeating: 0, count: 32)
            }
        }
        let neighbours = neighbours(component)
        let acPrediction = buffers.acPrediction[number] != 0
        let quantiser = Int(buffers.quantisers[number])
        let topRow = component >= 4 || component < 2
        let leftColumn = component >= 4 || component & 1 == 0
        let direction: Int
        let prediction: Int
        let leftGradient = abs(neighbours.left &- neighbours.aboveLeft)
        if leftGradient < abs(neighbours.aboveLeft &- neighbours.above) {
            prediction = neighbours.above
            direction = 1
            if acPrediction, neighbours.hasAbove {
                let source = buffers.acRows + (column &* 32 &+ Self.rowSlot(component) &* 8)
                let other = Int(buffers.quantisers[number &- (topRow ? columns : 0)])
                Self.copyPrediction(source, into: block, step: 1, from: other, to: quantiser)
            }
        } else {
            prediction = neighbours.left
            direction = 0
            if acPrediction, neighbours.hasLeft {
                let source = buffers.acColumns + Self.columnSlot(component) &* 8
                let other = Int(buffers.quantisers[number &- (leftColumn ? 1 : 0)])
                Self.copyPrediction(source, into: block, step: 8, from: other, to: quantiser)
            }
        }
        let scaler = component < 4 ? dcScalerLuma : dcScalerChroma
        let reciprocal = Int(MPEG4Tables.dcScalerReciprocal[scaler])
        block[0] &+= Int16(truncatingIfNeeded: ((prediction &+ (scaler >> 1)) &* reciprocal) >> 18)
        return direction
    }

    /// Copies seven stored coefficients into the block's first row (`step` 1) or column (8),
    /// rescaled when the neighbour used another quantiser.
    private static func copyPrediction(
        _ source: UnsafeMutablePointer<Int16>,
        into block: UnsafeMutablePointer<Int16>,
        step: Int,
        from other: Int,
        to quantiser: Int
    ) {
        let half = quantiser >> 1
        for index in 1..<8 {
            let stored = Int(source[index &- 1])
            if other == quantiser {
                block[index &* step] = Int16(truncatingIfNeeded: stored)
            } else {
                let value = stored &* other
                let scaled = value < 0 ? (value &- half) / quantiser : (value &+ half) / quantiser
                block[index &* step] = Int16(truncatingIfNeeded: scaled)
            }
        }
    }

    /// Blocks A (left), B (above left) and C (above): inside this macroblock, or in a
    /// neighbouring one of the same video packet, or mid-grey.
    private func neighbours(_ component: Int) -> Neighbours {
        let number = macroblock
        let slices = buffers.slices
        let chroma = component >= 4
        let topRow = chroma || component < 2
        let leftColumn = chroma || component & 1 == 0
        let leftTable = chroma ? component : component ^ 1
        let aboveTable = chroma ? component : component ^ 2
        let cornerTable = chroma ? component : component ^ 3
        let leftOffset = leftColumn ? -1 : 0
        let aboveOffset = topRow ? -columns : 0
        let leftInside = component == 1 || component == 3
        let aboveInside = component == 2 || component == 3
        let up = row > 0 && topRow && slices[number] == slices[number &- columns]
        let left = column > 0 && leftColumn && slices[number] == slices[number &- 1]
        var corner = component == 3 || (component == 1 && up) || (component == 2 && left)
        if row > 0, column > 0, component == 0 || chroma {
            corner = slices[number] == slices[number &- 1 &- columns]
        }
        func dc(_ offset: Int, _ table: Int) -> Int {
            Int(buffers.dcStore[(number &+ offset) &* 6 &+ table])
        }
        var result = Neighbours()
        if leftInside || left {
            result.left = dc(leftOffset, leftTable)
            result.hasLeft = true
        }
        if corner {
            result.aboveLeft = dc(aboveOffset &+ leftOffset, cornerTable)
        }
        if aboveInside || up {
            result.above = dc(aboveOffset, aboveTable)
            result.hasAbove = true
        }
        return result
    }
}
