import Foundation
import Testing

@testable import DirnexCore

/// Undoing the zlib Matroska muxers wrap PGS frames in (PLAN.md §M45 ▸ Slice 8).
@Suite("Zlib inflate")
struct ZlibInflateTests {
    @Test("a stream comes back as it was, however much it grows", arguments: [0, 1, 4096, 1_000_000])
    func whole(count: Int) {
        let bytes = (0..<count).map { UInt8(truncatingIfNeeded: $0 / 1000) }
        #expect(ZlibInflate.inflated(Data(MKV.zlib(bytes)), limit: 1 << 24) == Data(bytes))
    }

    @Test("Python's zlib.compress(b'PGS' * 4), written down")
    func known() {
        let stream: [UInt8] = [
            0x78, 0x9C, 0x0B, 0x70, 0x0F, 0x0E, 0x80, 0x21, 0x00, 0x17, 0xC4, 0x03, 0xA9
        ]
        #expect(ZlibInflate.inflated(Data(stream), limit: 100) == Data("PGSPGSPGSPGS".utf8))
    }

    @Test("what comes to the limit is read, and a byte more is not")
    func limit() {
        let stream = Data(MKV.zlib(Array(repeating: 7, count: 10000)))
        #expect(ZlibInflate.inflated(stream, limit: 10000)?.count == 10000)
        #expect(ZlibInflate.inflated(stream, limit: 9999) == nil)
    }

    @Test("a stream cut short, one with a wrong checksum, and bytes that are none are refused")
    func damaged() {
        let stream = MKV.zlib(Array("a line of a film".utf8))
        for count in 0..<stream.count {
            #expect(
                ZlibInflate.inflated(Data(stream[..<count]), limit: 100) == nil,
                "\(count) bytes"
            )
        }
        var wrong = stream
        wrong[wrong.count - 1] ^= 1
        #expect(ZlibInflate.inflated(Data(wrong), limit: 100) == nil)
        #expect(ZlibInflate.inflated(Data([1, 2, 3, 4]), limit: 100) == nil)
    }

    @Test("a slice of a larger buffer is read from its own start")
    func slice() {
        let stream = MKV.zlib([1, 2, 3])
        let buffer = Data([9, 9, 9] + stream + [9])
        #expect(ZlibInflate.inflated(buffer[3..<(3 + stream.count)], limit: 10) == Data([1, 2, 3]))
    }
}
