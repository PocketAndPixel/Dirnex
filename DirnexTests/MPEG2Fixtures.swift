import Foundation

/// MPEG-2 video in Matroska for the player's tests. No encoder on this Mac writes MPEG-2, so the
/// pictures are written here to ISO/IEC 13818-2: intra pictures of one grey each, every block its DC
/// coefficient alone, which a decoder can only give back as that grey. What VideoToolbox makes of them
/// is the test; nothing binary is checked in.
enum MPEG2Fixtures {
    /// A PAL Matroska file as mkvmerge writes one: 720 × 576 shown at 768 × 576, the sequence headers
    /// as the track's private data and again at the start of every picture, one picture of each of
    /// `lumas` every 40 ms.
    nonisolated static func writeMovie(to url: URL, lumas: [Int]) throws {
        let headers = headers(width: 720, height: 576)
        let packets = lumas.enumerated().map { index, luma in
            MatroskaFixtures.Packet(
                data: headers + picture(width: 720, height: 576, luma: luma, number: index),
                milliseconds: index * 40
            )
        }
        var track = MatroskaFixtures.Track(
            number: 1,
            isVideo: true,
            codecID: "V_MPEG2",
            codecPrivate: headers,
            packets: packets
        )
        track.width = 720
        track.height = 576
        track.displayWidth = 768
        track.displayHeight = 576
        try MatroskaFixtures.write([track], duration: Double(lumas.count) * 0.04, to: url)
    }

    /// The sequence header (§6.2.2.1: 4:3, 25 frames, no quantiser matrices), its extension (Main
    /// profile at Main level, progressive 4:2:0) and a sequence display extension stating PAL and
    /// BT.470BG for all three colour codes, as the PAL file this was found on states them.
    nonisolated static func headers(width: Int, height: Int) -> Data {
        var sequence = Bits()
        sequence.put(width, 12)
        sequence.put(height, 12)
        sequence.put(2, 4)
        sequence.put(3, 4)
        sequence.put(20000, 18)
        sequence.put(1, 1)
        sequence.put(112, 10)
        sequence.put(0, 3)
        var sequenceExtension = Bits()
        sequenceExtension.put(1, 4)
        sequenceExtension.put(0x48, 8)
        sequenceExtension.put(1, 1)
        sequenceExtension.put(1, 2)
        sequenceExtension.put(0, 16)
        sequenceExtension.put(1, 1)
        sequenceExtension.put(0, 8)
        sequenceExtension.put(1, 1)
        sequenceExtension.put(0, 7)
        var display = Bits()
        display.put(2, 4)
        display.put(1, 3)
        display.put(1, 1)
        for code in [5, 5, 5] {
            display.put(code, 8)
        }
        display.put(width, 14)
        display.put(1, 1)
        display.put(height, 14)
        return unit(0xB3, sequence) + unit(0xB5, sequenceExtension) + unit(0xB5, display)
    }

    /// An intra frame picture of `luma` throughout, with grey chroma: its header, its coding
    /// extension, and a slice for each row of macroblocks.
    nonisolated static func picture(width: Int, height: Int, luma: Int, number: Int) -> Data {
        var header = Bits()
        header.put(number % 1024, 10)
        header.put(1, 3)
        header.put(0xFFFF, 16)
        header.put(0, 1)
        // Coding extension: every f_code 15, 8-bit DC, a frame picture predicted and transformed by
        // frames, the first VLC table, zigzag, progressive 4:2:0.
        var coding = Bits()
        coding.put(8, 4)
        coding.put(0xFFFF, 16)
        coding.put(0, 2)
        coding.put(3, 2)
        coding.put("0100000110")
        var data = unit(0x00, header) + unit(0xB5, coding)
        for row in 0..<(height + 15) / 16 {
            var slice = Bits()
            slice.put(8, 5)
            slice.put(0, 1)
            for column in 0..<(width + 15) / 16 {
                // One macroblock on from the last, intra. A slice resets the DC predictors to 128,
                // so the first luma block carries the step to `luma` and every other block none.
                slice.put("11")
                for block in 0..<4 {
                    slice.lumaDC(column == 0 && block == 0 ? luma - 128 : 0)
                    slice.put(endOfBlock)
                }
                for _ in 0..<2 {
                    slice.put("00")
                    slice.put(endOfBlock)
                }
            }
            data += unit(UInt8(row + 1), slice)
        }
        return data
    }

    /// Table B.14's end of block.
    nonisolated private static let endOfBlock = "10"

    nonisolated private static func unit(_ code: UInt8, _ bits: Bits) -> Data {
        Data([0, 0, 1, code] + bits.bytes)
    }

    /// Bits written most significant first, the last byte filled out with zeros.
    private struct Bits {
        private(set) var bytes: [UInt8] = []
        private var count = 0

        nonisolated mutating func put(_ value: Int, _ width: Int) {
            for shift in stride(from: width - 1, through: 0, by: -1) {
                if count % 8 == 0 { bytes.append(0) }
                if value >> shift & 1 == 1 { bytes[bytes.count - 1] |= 0x80 >> UInt8(count % 8) }
                count += 1
            }
        }

        nonisolated mutating func put(_ code: String) {
            for bit in code {
                put(bit == "1" ? 1 : 0, 1)
            }
        }

        /// A luma block's DC difference: its size by Table B.12, then the difference in that many
        /// bits, a negative one less one.
        nonisolated mutating func lumaDC(_ difference: Int) {
            let sizes = ["100", "00", "01", "101", "110", "1110", "11110", "111110", "1111110"]
            let size = Int.bitWidth - abs(difference).leadingZeroBitCount
            put(sizes[size])
            if size > 0 { put(difference > 0 ? difference : difference + (1 << size) - 1, size) }
        }
    }
}
