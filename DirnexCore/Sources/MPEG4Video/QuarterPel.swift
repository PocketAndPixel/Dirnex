// Written from docs/MPEG4-VIDEO.md ▸ Quarter-pel ▸ A block's prediction, which describes FFmpeg's
// decoder in our own words. Nothing here is translated from FFmpeg's code.

/// Quarter-pel prediction of an 8 × 8 or 16 × 16 luma block: a window one sample larger than the
/// block, filtered to half samples with its edges mirrored, and averaged to quarter samples.
enum QuarterPel {
    // swiftlint:disable function_parameter_count
    /// Predicts a `size` × `size` block at `(x, y)` in quarter samples into `target`. With `field`
    /// 0 or 1 it reads that field of the plane, as `PictureDecoder.predictBlock` does. A window
    /// reaching past the edge reads each sample at the nearest place inside the plane.
    static func predict(
        _ plane: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        field: Int = -1,
        x: Int,
        y: Int,
        size: Int,
        roundingType: Int,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        // swiftlint:enable function_parameter_count
        let startX = x >> 2, startY = y >> 2
        let framed = field < 0
        let viewRows = framed ? height : height >> 1
        let inside = startX >= 0 && startX &+ size < width && startY >= 0 && startY &+ size < viewRows
        // The window when it has to be clamped, the filtered rows (n + 1 of them), the filtered
        // columns, and one line padded with its mirrored samples.
        withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 17 * 17 + 16 * 17 + 16 * 16) { buffer in
            withUnsafeTemporaryAllocation(of: Int32.self, capacity: 24) { line in
                let scratch = buffer.baseAddress!
                var window = UnsafePointer(scratch)
                var windowStride = 17
                if inside {
                    let step = framed ? width : width << 1
                    window = plane + ((framed ? 0 : field &* width) &+ startY &* step &+ startX)
                    windowStride = step
                } else {
                    for row in 0...size {
                        let planeRow = framed ? startY &+ row : ((startY &+ row) << 1) &+ field
                        let source = plane + min(max(planeRow, 0), height &- 1) &* width
                        for column in 0...size {
                            scratch[row &* 17 &+ column] = source[
                                min(max(startX &+ column, 0), width &- 1)
                            ]
                        }
                    }
                }
                let block = Block(
                    window: window,
                    stride: windowStride,
                    size: size,
                    roundingType: roundingType,
                    rows: scratch + 17 * 17,
                    columns: scratch + 17 * 17 + 16 * 17,
                    line: line.baseAddress!
                )
                block.predict(phaseX: x & 3, phaseY: y & 3, into: target, stride: stride)
            }
        }
    }

    /// One block's window and the buffers its stages write.
    private struct Block {
        let window: UnsafePointer<UInt8>
        let stride: Int
        let size: Int
        let roundingType: Int
        /// H, `size` wide and `size` + 1 rows, or G made from it, packed.
        let rows: UnsafeMutablePointer<UInt8>
        /// V of whatever it filtered, `size` × `size`, packed.
        let columns: UnsafeMutablePointer<UInt8>
        let line: UnsafeMutablePointer<Int32>

        /// The prediction for one phase, by the doc's two tables.
        func predict(phaseX: Int, phaseY: Int, into target: UnsafeMutablePointer<UInt8>, stride: Int) {
            let side = size
            switch (phaseX, phaseY) {
            case (0, 0):
                for row in 0..<side {
                    (target + row &* stride).update(from: window + row &* self.stride, count: side)
                }
            case (_, 0):
                if phaseX == 2 {
                    filterRows(window, self.stride, count: side, into: target, stride)
                } else {
                    filterRows(window, self.stride, count: side, into: rows, side)
                    average(
                        window + (phaseX == 3 ? 1 : 0),
                        self.stride,
                        rows,
                        side,
                        count: side,
                        into: target,
                        stride
                    )
                }
            case (0, _):
                if phaseY == 2 {
                    filterColumns(window, self.stride, into: target, stride)
                } else {
                    filterColumns(window, self.stride, into: columns, side)
                    let shifted = window + (phaseY == 3 ? self.stride : 0)
                    average(shifted, self.stride, columns, side, count: side, into: target, stride)
                }
            default:
                // H over all `size` + 1 rows, and for an odd x, G: H averaged with F or F one column on.
                filterRows(window, self.stride, count: side &+ 1, into: rows, side)
                if phaseX != 2 {
                    let shifted = window + (phaseX == 3 ? 1 : 0)
                    average(shifted, self.stride, rows, side, count: side &+ 1, into: rows, side)
                }
                if phaseY == 2 {
                    filterColumns(rows, side, into: target, stride)
                } else {
                    filterColumns(rows, side, into: columns, side)
                    let shifted = rows + (phaseY == 3 ? side : 0)
                    average(shifted, side, columns, side, count: side, into: target, stride)
                }
            }
        }

        /// H: each of `count` rows of `size` + 1 samples filtered to `size` half samples.
        private func filterRows(
            _ source: UnsafePointer<UInt8>,
            _ sourceStride: Int,
            count: Int,
            into target: UnsafeMutablePointer<UInt8>,
            _ targetStride: Int
        ) {
            for row in 0..<count {
                filterLine(
                    source + row &* sourceStride,
                    step: 1,
                    into: target + row &* targetStride,
                    step: 1
                )
            }
        }

        /// V: each of `size` columns of `size` + 1 samples filtered to `size` half samples.
        private func filterColumns(
            _ source: UnsafePointer<UInt8>,
            _ sourceStride: Int,
            into target: UnsafeMutablePointer<UInt8>,
            _ targetStride: Int
        ) {
            for column in 0..<size {
                filterLine(
                    source + column,
                    step: sourceStride,
                    into: target + column,
                    step: targetStride
                )
            }
        }

        /// The half-sample filter over one line of `size` + 1 samples `step` apart: weights 20, −6, 3
        /// and −1 on the pairs either side of each half sample, the samples past either end mirrored
        /// about it, and the sum divided by 32 with the rounding type.
        @inline(__always)
        private func filterLine(
            _ source: UnsafePointer<UInt8>,
            step: Int,
            into target: UnsafeMutablePointer<UInt8>,
            step targetStep: Int
        ) {
            let side = size
            // line[j] is sample j − 3, so the taps of half sample k are line[k ... k + 7].
            for index in 0..<(side &+ 7) {
                var sample = index &- 3
                if sample < 0 {
                    sample = -1 &- sample
                } else if sample > side {
                    sample = 2 &* side &+ 1 &- sample
                }
                line[index] = Int32(source[sample &* step])
            }
            let bias = Int32(16 &- roundingType)
            for index in 0..<side {
                let taps = line + index
                var sum = 20 &* (taps[3] &+ taps[4]) &- 6 &* (taps[2] &+ taps[5])
                sum = sum &+ 3 &* (taps[1] &+ taps[6]) &- (taps[0] &+ taps[7])
                let value = (sum &+ bias) >> 5
                target[index &* targetStep] = UInt8(truncatingIfNeeded: min(max(value, 0), 255))
            }
        }

        // swiftlint:disable function_parameter_count
        /// The average of two blocks `size` wide and `count` rows, `(a + b + 1 − r) / 2` rounding down.
        private func average(
            _ first: UnsafePointer<UInt8>,
            _ firstStride: Int,
            _ second: UnsafePointer<UInt8>,
            _ secondStride: Int,
            count: Int,
            into target: UnsafeMutablePointer<UInt8>,
            _ targetStride: Int
        ) {
            // swiftlint:enable function_parameter_count
            let rounding = 1 &- roundingType
            for row in 0..<count {
                let one = first + row &* firstStride
                let other = second + row &* secondStride
                let out = target + row &* targetStride
                for column in 0..<size {
                    out[column] = UInt8(
                        truncatingIfNeeded: (Int(one[column]) &+ Int(other[column]) &+ rounding) >> 1
                    )
                }
            }
        }
    }
}
