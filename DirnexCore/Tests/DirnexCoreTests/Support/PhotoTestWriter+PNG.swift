import Foundation
import zlib

@testable import DirnexCore

/// The PNGs ``PhotoTestWriter`` makes (PLAN.md §M46 ▸ Slice 11): the chunks a test names around a
/// picture whose bytes stand for its data.
extension PhotoTestWriter {
    struct PNG {
        /// Whole chunks between `IHDR` and the picture's data.
        var head: [[UInt8]] = []
        /// Whole chunks between the picture's data and `IEND`.
        var tail: [[UInt8]] = []
        /// Whether Apple's `iDOT` stands right before the data, as in every PNG macOS writes.
        var hasDataIndex = false
        /// Bytes after `IEND`.
        var trailing: [UInt8] = []

        static let header = PNGMetadataFile.chunk("IHDR", [0, 0, 0, 8, 0, 0, 0, 8, 8, 2, 0, 0, 0])
        static let dataIndex = PNGMetadataFile.chunk("iDOT", Array(repeating: 1, count: 28))
        static let picture = PNGMetadataFile.chunk("IDAT", Array(repeating: 0x5A, count: 60))
            + PNGMetadataFile.chunk("IDAT", Array(repeating: 0xA5, count: 21))

        func bytes() -> [UInt8] {
            PNGMetadataFile.signature + Self.header + head.flatMap(\.self)
                + (hasDataIndex ? Self.dataIndex : []) + Self.picture + tail.flatMap(\.self)
                + PNGMetadataFile.chunk("IEND", []) + trailing
        }
    }

    static func text(_ keyword: String, _ text: String) -> [UInt8] {
        PNGMetadataFile.chunk("tEXt", Array("\(keyword)\0\(text)".utf8))
    }

    static func compressedText(_ keyword: String, _ text: String) -> [UInt8] {
        PNGMetadataFile.chunk("zTXt", Array("\(keyword)\0\0".utf8) + deflated(Array(text.utf8)))
    }

    static func xmpChunk(_ packet: String, compressed: Bool = false) -> [UInt8] {
        let head = Array("\(PNGMetadataFile.xmpKeyword)\0".utf8) + [compressed ? 1 : 0, 0, 0, 0]
        return PNGMetadataFile.chunk(
            "iTXt", head + (compressed ? deflated(Array(packet.utf8)) : Array(packet.utf8))
        )
    }

    /// ImageMagick's text holding `bytes` as hexadecimal digits, compressed as it writes one.
    static func rawProfile(_ name: String, _ bytes: [UInt8]) -> [UInt8] {
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let lines = stride(from: 0, to: hex.count, by: 72).map { start in
            String(hex.dropFirst(start).prefix(72)) + "\n"
        }
        let size = String(format: "%8d", bytes.count)
        return compressedText("Raw profile type \(name)", "\n\(name)\n\(size)\n" + lines.joined())
    }

    private static func deflated(_ bytes: [UInt8]) -> [UInt8] {
        var size = compressBound(uLong(bytes.count))
        var output = [UInt8](repeating: 0, count: Int(size))
        precondition(compress(&output, &size, bytes, uLong(bytes.count)) == Z_OK)
        return Array(output.prefix(Int(size)))
    }
}
