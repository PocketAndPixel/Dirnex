// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Bitplanes); the Norm-6 code's numbers are
// FFmpeg's, in VC1InterTables (NOTICE).

/// A bitplane (ST 421 §8.7): one bit a macroblock, kept a byte each, in rows.
enum VC1Bitplane {
    /// How the plane was coded: in the picture header, or a bit in each macroblock (raw).
    enum Coding {
        case header
        case raw
    }

    private enum Mode {
        case raw
        case normal2
        case differential2
        case normal6
        case differential6
        case rowSkip
        case columnSkip
    }

    static let normal6 = VC1Code(
        codes: VC1Tables.normal6Codes,
        lengths: VC1Tables.normal6Lengths,
        rootBits: 9
    )

    /// Reads a plane of `columns` × `rows` into `plane`, or nil for bits no code holds. A raw plane
    /// leaves `plane` as it was: its bits come in the macroblocks, and INVERT does not apply.
    static func read(
        _ reader: inout VC1BitReader,
        into plane: UnsafeMutablePointer<UInt8>,
        columns: Int,
        rows: Int
    ) -> Coding? {
        let invert = UInt8(reader.read(1))
        let mode = readMode(&reader)
        switch mode {
        case .raw:
            return .raw
        case .normal2, .differential2:
            readNormal2(&reader, plane, count: columns * rows)
        case .normal6, .differential6:
            guard readNormal6(&reader, plane, columns: columns, rows: rows) else { return nil }
        case .rowSkip:
            readRowSkip(&reader, plane, stride: columns, columns: columns, rows: rows)
        case .columnSkip:
            readColumnSkip(&reader, plane, stride: columns, columns: columns, rows: rows)
        }
        if mode == .differential2 || mode == .differential6 {
            undoDifferences(plane, columns: columns, rows: rows, invert: invert)
        } else if invert != 0 {
            for index in 0..<columns * rows {
                plane[index] ^= 1
            }
        }
        return .header
    }

    /// IMODE (Table 69): 10 Norm-2, 11 Norm-6, 010 row-skip, 011 column-skip, 001 Diff-2,
    /// 0001 Diff-6 and 0000 raw.
    private static func readMode(_ reader: inout VC1BitReader) -> Mode {
        if reader.readBit() { return reader.readBit() ? .normal6 : .normal2 }
        if reader.readBit() { return reader.readBit() ? .columnSkip : .rowSkip }
        if reader.readBit() { return .differential2 }
        return reader.readBit() ? .differential6 : .raw
    }

    /// Norm-2 (§8.7.3.3): an odd plane's first bit alone, then pairs in raster order, 0 for 00,
    /// 100 for 10, 101 for 01 and 11 for 11, the first of a pair written first.
    private static func readNormal2(
        _ reader: inout VC1BitReader,
        _ plane: UnsafeMutablePointer<UInt8>,
        count: Int
    ) {
        var index = 0
        if count & 1 == 1 {
            plane[0] = UInt8(reader.read(1))
            index = 1
        }
        while index < count {
            let pair: (UInt8, UInt8) = !reader.readBit() ? (0, 0)
                : reader.readBit() ? (1, 1)
                : reader.readBit() ? (0, 1) : (1, 0)
            plane[index] = pair.0
            plane[index + 1] = pair.1
            index += 2
        }
    }

    /// Norm-6 (§8.7.3.4): tiles of six bits, then the columns left of them by column-skip and the
    /// row above them by row-skip. False for bits no code holds.
    private static func readNormal6(
        _ reader: inout VC1BitReader,
        _ plane: UnsafeMutablePointer<UInt8>,
        columns: Int,
        rows: Int
    ) -> Bool {
        if rows % 3 == 0, columns % 3 != 0 {
            // Tiles two wide and three high, from column (columns mod 2).
            var row = 0
            while row < rows {
                var column = columns & 1
                while column < columns {
                    let tile = normal6.read(&reader)
                    guard tile >= 0 else { return false }
                    for bit in 0..<6 {
                        plane[(row + bit / 2) * columns + column + bit % 2] = UInt8(tile >> bit & 1)
                    }
                    column += 2
                }
                row += 3
            }
            if columns & 1 == 1 {
                readColumnSkip(&reader, plane, stride: columns, columns: 1, rows: rows)
            }
            return true
        }
        // Tiles three wide and two high, from row (rows mod 2) and column (columns mod 3).
        let skippedColumns = columns % 3
        var row = rows & 1
        while row < rows {
            var column = skippedColumns
            while column < columns {
                let tile = normal6.read(&reader)
                guard tile >= 0 else { return false }
                for bit in 0..<6 {
                    plane[(row + bit / 3) * columns + column + bit % 3] = UInt8(tile >> bit & 1)
                }
                column += 3
            }
            row += 2
        }
        if skippedColumns > 0 {
            readColumnSkip(&reader, plane, stride: columns, columns: skippedColumns, rows: rows)
        }
        if rows & 1 == 1 {
            readRowSkip(
                &reader, plane + skippedColumns, stride: columns, columns: columns - skippedColumns,
                rows: 1
            )
        }
        return true
    }

    /// Row-skip (§8.7.3.6): a bit a row, 0 leaving the row 0 and 1 followed by the row's bits.
    private static func readRowSkip(
        _ reader: inout VC1BitReader,
        _ plane: UnsafeMutablePointer<UInt8>,
        stride: Int,
        columns: Int,
        rows: Int
    ) {
        for row in 0..<rows {
            let line = plane + row * stride
            let coded = reader.readBit()
            for column in 0..<columns {
                line[column] = coded ? UInt8(reader.read(1)) : 0
            }
        }
    }

    /// Column-skip (§8.7.3.7): row-skip by columns.
    private static func readColumnSkip(
        _ reader: inout VC1BitReader,
        _ plane: UnsafeMutablePointer<UInt8>,
        stride: Int,
        columns: Int,
        rows: Int
    ) {
        for column in 0..<columns {
            let coded = reader.readBit()
            for row in 0..<rows {
                plane[row * stride + column] = coded ? UInt8(reader.read(1)) : 0
            }
        }
    }

    /// Diff-1 (§8.7.3.8): each bit exclusive-or its prediction, which is INVERT for the first bit,
    /// the bit to the left along the first row, the bit above down the first column, and elsewhere
    /// the bit to the left when it equals the one above, INVERT otherwise.
    private static func undoDifferences(
        _ plane: UnsafeMutablePointer<UInt8>,
        columns: Int,
        rows: Int,
        invert: UInt8
    ) {
        plane[0] ^= invert
        for column in 1..<max(columns, 1) {
            plane[column] ^= plane[column - 1]
        }
        for row in 1..<max(rows, 1) {
            let line = plane + row * columns, above = line - columns
            line[0] ^= above[0]
            for column in 1..<max(columns, 1) {
                line[column] ^= line[column - 1] == above[column] ? line[column - 1] : invert
            }
        }
    }
}
