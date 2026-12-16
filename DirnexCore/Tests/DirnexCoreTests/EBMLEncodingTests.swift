import Foundation
import Testing

@testable import DirnexCore

/// Writing EBML for an edit of a Matroska head (PLAN.md §M46 ▸ Slice 4): the `Void` that fills any gap
/// but one byte, a size written one byte wider for that gap, and a node that writes back the bytes it
/// was read from until something in it changes.
@Suite("EBML encoding")
struct EBMLEncodingTests {
    private func reader(_ bytes: [UInt8]) -> EBMLReader {
        EBMLReader(source: DataByteSource(Data(bytes)))
    }

    @Test("A Void fills a gap of every length from 2, and none of 1")
    func voids() throws {
        #expect(EBMLEncoding.void(length: 0) == nil)
        #expect(EBMLEncoding.void(length: 1) == nil)
        #expect(EBMLEncoding.void(length: 2) == [0xEC, 0x80])
        #expect(EBMLEncoding.void(length: 9) == [0xEC, 0x87] + [UInt8](repeating: 0, count: 7))
        // 128 is the last a one-byte size holds (126 bytes of data); 129 takes a two-byte size.
        #expect(EBMLEncoding.void(length: 128)?.prefix(2) == [0xEC, 0xFE])
        #expect(EBMLEncoding.void(length: 129)?.prefix(3) == [0xEC, 0x40, 0x7E])
        #expect(EBMLEncoding.void(length: 130)?.prefix(3) == [0xEC, 0x40, 0x7F])
        for length in Array(2...300) + [16384, 16385, 16386, 65536, 2_097_152, 2_097_153] {
            let void = try #require(EBMLEncoding.void(length: length), "\(length)")
            #expect(void.count == length)
            var reader = reader(void)
            let element = try #require(try reader.element(at: 0))
            #expect(element.id == UInt32(EBMLEncoding.voidID))
            #expect(element.end == UInt64(length), "\(length): one Void, exactly the gap")
        }
    }

    @Test("Sizes: the largest each width holds, all ones being unknown")
    func sizes() {
        #expect(EBMLEncoding.largestSize(width: 1) == 126)
        #expect(EBMLEncoding.largestSize(width: 2) == 16382)
        #expect(EBMLEncoding.largestSize(width: 8) == (UInt64(1) << 56) - 2)
        #expect(EBMLEncoding.minimalWidth(126) == 1)
        #expect(EBMLEncoding.minimalWidth(127) == 2)
        #expect(EBMLEncoding.sizeBytes(5, width: 1) == [0x85])
        #expect(EBMLEncoding.sizeBytes(5, width: 8) == [0x01, 0, 0, 0, 0, 0, 0, 5])
        #expect(EBMLEncoding.idBytes(0xEC) == [0xEC])
        #expect(EBMLEncoding.idBytes(0x1654AE6B) == [0x16, 0x54, 0xAE, 0x6B])
    }

    @Test("An unsigned value keeps the width it had while it fits there")
    func unsigned() {
        #expect(EBMLEncoding.unsignedData(0) == [0])
        #expect(EBMLEncoding.unsignedData(5, width: 4) == [0, 0, 0, 5])
        #expect(EBMLEncoding.unsignedData(0x1234, width: 1) == [0x12, 0x34])
        #expect(EBMLEncoding.unsignedData(0x0102_0304_0506_0708, width: 2).count == 8)
    }

    @Test("Widening: the same element one byte longer; an eight-byte size cannot widen")
    func widened() throws {
        let flag: [UInt8] = [0x88, 0x81, 0x01]
        let wider = try #require(EBMLEncoding.widened(flag))
        #expect(wider == [0x88, 0x40, 0x01, 0x01])
        var reader = reader(wider)
        let element = try #require(try reader.element(at: 0))
        #expect(try reader.unsigned(element) == 1)
        #expect(element.end == 4)
        #expect(EBMLEncoding.sizeWidth(ofHeader: wider[...]) == 2)
        #expect(EBMLEncoding.widened(EBMLWriter.element(0x88, [1], size: .eight)) == nil)
    }

    /// `Tracks` with two entries, written with an eight-byte size as Prism writes every size.
    private let tracks = EBMLWriter.parent(0x1654AE6B, [
        MKV.track(1, type: 1, codec: "V_MPEG4/ISO/AVC", [EBMLWriter.string(0x22B59C, "ger")]),
        MKV.track(2, type: 2, codec: "A_AAC", [EBMLWriter.uint(0x88, 0, width: 4)])
    ], size: .eight)

    private func node(_ bytes: [UInt8]) throws -> EBMLNode {
        var reader = reader(bytes)
        let element = try #require(try reader.element(at: 0))
        return try EBMLNode.read(element, opening: [0x1654AE6B, 0xAE], with: &reader)
    }

    @Test(
        "A node read and written unchanged gives back its bytes, wide sizes and wide values included"
    )
    func roundTrip() throws {
        let node = try node(tracks)
        #expect(node.encoded == tracks)
        #expect(node.encodedLength == tracks.count)
        #expect(node.sizeWidth == 8)
        #expect(node.children.count == 2)
    }

    @Test("A changed node keeps its size widths, widening only a size that no longer fits")
    func changed() throws {
        var node = try node(tracks)
        node.updateChildren(where: { $0.unsigned(0xD7) == 2 }, change: { entry in
            entry.setUnsigned(0x88, 1, default: 1)
            entry.setString(0x536E, String(repeating: "n", count: 200))
        })
        var reader = reader(node.encoded)
        let element = try #require(try reader.element(at: 0))
        #expect(element.dataOffset - element.offset == 12, "Tracks' eight-byte size kept")
        let entries = try reader.children(of: element)
        let second = try reader.children(of: entries[1])
        let flag = try #require(second.first { $0.id == 0x88 })
        #expect(try reader.unsigned(flag) == 1)
        #expect(try #require(flag.end) - flag.dataOffset == 4, "the flag's four bytes kept")
        let name = try #require(second.first { $0.id == 0x536E })
        #expect(try reader.string(name) == String(repeating: "n", count: 200))
        #expect(entries[1].dataOffset - entries[1].offset == 3, "the entry's size grew to two bytes")
    }

    @Test("A flag left out is added only when it differs from its default; an empty string removes")
    func defaults() throws {
        var node = try node(tracks)
        node.updateChildren(where: { $0.unsigned(0xD7) == 1 }, change: { entry in
            entry.setUnsigned(0x55AA, 0, default: 0)
            entry.setString(0x22B59C, "")
        })
        #expect(!node.children[0].hasChild(0x55AA))
        #expect(!node.children[0].hasChild(0x22B59C))
        node.updateChildren(
            where: { $0.unsigned(0xD7) == 1 },
            change: { $0.setUnsigned(0x55AA, 1, default: 0) }
        )
        #expect(node.children[0].unsigned(0x55AA) == 1)
    }

    @Test("A first CRC-32 is worked out again over the children after it, stored little-endian")
    func checksum() throws {
        let body = [
            EBMLWriter.string(0x7BA9, "A made-up title"),
            EBMLWriter.uint(0x2AD7B1, 1_000_000)
        ]
        let info = EBMLWriter.parent(0x1549A966, [EBMLWriter.element(0xBF, [0, 0, 0, 0])] + body)
        var reader = reader(info)
        let element = try #require(try reader.element(at: 0))
        var node = try EBMLNode.read(element, opening: [0x1549A966], with: &reader)
        node.setString(0x7BA9, "Another made-up title")
        // Info's ID and one-byte size, then the CRC-32's ID, size and four bytes, then the rest.
        let encoded = node.encoded
        let sum = CRC32.checksum(of: Data(encoded.dropFirst(5 + 6)))
        #expect(
            Array(encoded[7..<11]) == (0..<4).map { UInt8(
                truncatingIfNeeded: sum >> (8 * UInt32($0))
            ) }
        )
        #expect(encoded.count == node.encodedLength)
    }

    @Test("A CRC-32 that is not its parent's first child, or not four bytes, is refused")
    func checksumElsewhere() throws {
        for children in [
            [EBMLWriter.string(0x7BA9, "t"), EBMLWriter.element(0xBF, [0, 0, 0, 0])],
            [EBMLWriter.element(0xBF, [0, 0, 0])]
        ] {
            let info = EBMLWriter.parent(0x1549A966, children)
            var reader = reader(info)
            let element = try #require(try reader.element(at: 0))
            #expect(throws: MatroskaEditRefusal.checksummed) {
                try EBMLNode.read(element, opening: [0x1549A966], with: &reader)
            }
        }
    }
}
