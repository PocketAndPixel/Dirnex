// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Overlap smoothing); nothing here is FFmpeg's.

/// Overlap smoothing (ST 421 §8.5 and §8.5.1), on intra blocks' inverse transform output before 128 is
/// added: across every edge between two 8×8 blocks of an I-picture, and every edge between two intra
/// blocks of a P-picture, when OVERLAP is set and PQUANT is 9 or more. All the vertical edges first,
/// then the horizontal ones, each moving two samples on either side.
enum VC1Overlap {
    /// Smooths a plane of `columns` × `rows` blocks at `samples`, `8 · columns` samples to a row, then
    /// writes it to `plane` with 128 added, clamped to 0…255. With `intra` (a `VC1Edges` byte a block,
    /// `columns` to a row), only the edges between two blocks it marks intra are smoothed, and only
    /// those blocks written.
    static func smooth(
        _ samples: UnsafeMutablePointer<Int16>,
        into plane: UnsafeMutablePointer<UInt8>,
        columns: Int,
        rows: Int,
        intra: UnsafePointer<UInt8>?
    ) {
        let stride = 8 * columns
        func isIntra(_ x: Int, _ y: Int) -> Bool {
            intra.map { $0[y * columns + x] & VC1Edges.intra != 0 } ?? true
        }
        for y in 0..<rows {
            for x in 1..<max(columns, 1) where isIntra(x - 1, y) && isIntra(x, y) {
                smoothVertical(samples + y * 8 * stride + x * 8, stride: stride)
            }
        }
        for y in 1..<max(rows, 1) {
            for x in 0..<columns where isIntra(x, y - 1) && isIntra(x, y) {
                smoothHorizontal(samples + y * 8 * stride + x * 8, stride: stride)
            }
        }
        for y in 0..<rows {
            for x in 0..<columns where isIntra(x, y) {
                let offset = y * 8 * stride + x * 8
                for row in 0..<8 {
                    let source = samples + offset + row * stride, target = plane + offset + row * stride
                    for column in 0..<8 {
                        target[column] = UInt8(
                            truncatingIfNeeded: min(max(Int32(source[column]) + 128, 0), 255)
                        )
                    }
                }
            }
        }
    }

    /// The vertical edge whose right-hand column starts at `samples`, for eight rows: a0 and a1 to its
    /// left, b1 and b0 to its right. Rows numbered from 1 within the block round by r0 = 4 and r1 = 3
    /// when odd, 3 and 4 when even.
    private static func smoothVertical(_ samples: UnsafeMutablePointer<Int16>, stride: Int) {
        for row in 0..<8 {
            let line = samples + row * stride
            filter(line - 2, line - 1, line, line + 1, odd: row & 1 == 0)
        }
    }

    /// The horizontal edge whose lower row starts at `samples`, for eight columns: p0 and p1 above it,
    /// q1 and q0 below, rounded by column as `smoothVertical` rounds by row.
    private static func smoothHorizontal(_ samples: UnsafeMutablePointer<Int16>, stride: Int) {
        for column in 0..<8 {
            let point = samples + column
            filter(point - 2 * stride, point - stride, point, point + stride, odd: column & 1 == 0)
        }
    }

    /// The core filter on (x0, x1, x2, x3): y = (M · x + (r0, r1, r0, r1)) >> 3, M's rows being
    /// (7, 0, 0, 1), (−1, 7, 1, 1), (1, 1, 7, −1) and (1, 0, 0, 7).
    @inline(__always)
    private static func filter(
        _ first: UnsafeMutablePointer<Int16>,
        _ second: UnsafeMutablePointer<Int16>,
        _ third: UnsafeMutablePointer<Int16>,
        _ fourth: UnsafeMutablePointer<Int16>,
        odd: Bool
    ) {
        let r0: Int32 = odd ? 4 : 3, r1: Int32 = odd ? 3 : 4
        let x0 = Int32(first.pointee), x1 = Int32(second.pointee)
        let x2 = Int32(third.pointee), x3 = Int32(fourth.pointee)
        first.pointee = Int16(truncatingIfNeeded: (7 * x0 + x3 + r0) >> 3)
        second.pointee = Int16(truncatingIfNeeded: (-x0 + 7 * x1 + x2 + x3 + r1) >> 3)
        third.pointee = Int16(truncatingIfNeeded: (x0 + x1 + 7 * x2 - x3 + r0) >> 3)
        fourth.pointee = Int16(truncatingIfNeeded: (x0 + 7 * x3 + r1) >> 3)
    }
}
