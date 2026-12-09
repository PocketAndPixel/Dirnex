// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); nothing here is FFmpeg's.

/// Reads a picture's bits, most significant first (ST 421 §4.10).
///
/// The bytes are copied into a buffer with zeros after them, so a read near the end never looks past
/// the allocation, and a read past the end gives zeros.
struct VC1BitReader {
    private let bytes: UnsafeMutablePointer<UInt8>
    /// The picture's length in bits.
    let bitCount: Int
    /// The next bit to read.
    var position = 0

    /// Copies `packet` into a buffer the caller frees with `free()`.
    init(_ packet: UnsafeRawBufferPointer) {
        let padding = 16
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: packet.count + padding)
        buffer.initialize(repeating: 0, count: packet.count + padding)
        if let base = packet.baseAddress, !packet.isEmpty {
            buffer.update(from: base.assumingMemoryBound(to: UInt8.self), count: packet.count)
        }
        bytes = buffer
        bitCount = packet.count &* 8
    }

    func free() {
        bytes.deallocate()
    }

    /// True once a read has gone past the last bit.
    var isOverrun: Bool {
        position > bitCount
    }

    /// The next `count` bits (1 to 32) without consuming them.
    @inline(__always)
    func peek(_ count: Int) -> UInt32 {
        let byte = position &>> 3
        guard byte < (bitCount &>> 3) &+ 8 else { return 0 }
        let word = UnsafeRawPointer(bytes + byte).loadUnaligned(as: UInt64.self).bigEndian
        return UInt32(truncatingIfNeeded: (word &<< UInt64(position & 7)) &>> UInt64(64 &- count))
    }

    @inline(__always)
    mutating func skip(_ count: Int) {
        position &+= count
    }

    @inline(__always)
    mutating func read(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let value = peek(count)
        position &+= count
        return Int(value)
    }

    @inline(__always)
    mutating func readBit() -> Bool {
        read(1) != 0
    }

    /// The number of 1 bits before a 0, reading at most `limit` bits: the codes of ST 421 Tables 37
    /// and 39 (MVRANGE, TRANSACFRM) and the like, where `limit` 1 bits end the code with no 0.
    mutating func readOnes(limit: Int) -> Int {
        var count = 0
        while count < limit, readBit() {
            count &+= 1
        }
        return count
    }

    /// The number of 0 bits before a 1, reading at most `limit` bits: ESCMODE (Table 58) and
    /// ESCLVLSZ's efficient code (Table 60), where `limit` 0 bits end the code with no 1.
    mutating func readZeros(limit: Int) -> Int {
        var count = 0
        while count < limit, !readBit() {
            count &+= 1
        }
        return count
    }
}

/// A variable-length code as a lookup table (ST 421 §4.10's `vlc_decode`): the next `rootBits` bits
/// index a root, whose entry is either a symbol and its length or the place and width of a second
/// table for the longer codes. Built once and never freed.
final class VC1Code: @unchecked Sendable {
    /// At or above 0, a symbol: `symbol << 8 | length`. Below 0, a second table:
    /// `-(offset << 8 | width)`. `invalid` for bits no code begins with.
    private let table: UnsafeMutablePointer<Int32>
    private let rootBits: Int
    static let invalid = Int32.min

    /// The code whose symbol `s` is `codes[s]`, `lengths[s]` bits long. A length of 0 is a symbol
    /// with no code.
    init(codes: [UInt32], lengths: [UInt8], rootBits: Int) {
        var table = [Int32](repeating: VC1Code.invalid, count: 1 << rootBits)
        var long: [Int: [LongCode]] = [:]
        for symbol in codes.indices where lengths[symbol] > 0 {
            let code = Int(codes[symbol]), length = Int(lengths[symbol])
            if length <= rootBits {
                let spread = rootBits - length
                let start = code << spread
                for index in start..<start + (1 << spread) {
                    table[index] = Int32(symbol << 8 | length)
                }
            } else {
                long[code >> (length - rootBits), default: []].append(
                    LongCode(code: code, length: length, symbol: symbol)
                )
            }
        }
        for prefix in long.keys.sorted() {
            let group = long[prefix]!
            let width = group.map(\.length).max()! - rootBits
            let offset = table.count
            table += [Int32](repeating: VC1Code.invalid, count: 1 << width)
            table[prefix] = -Int32(offset << 8 | width)
            for entry in group {
                let rest = entry.length - rootBits
                let spread = width - rest
                let start = offset + (entry.code & (1 << rest - 1)) << spread
                for index in start..<start + (1 << spread) {
                    table[index] = Int32(entry.symbol << 8 | rest)
                }
            }
        }
        self.table = UnsafeMutablePointer<Int32>.allocate(capacity: table.count)
        self.table.initialize(from: table, count: table.count)
        self.rootBits = rootBits
    }

    /// A code longer than the root, kept until its second table is built.
    private struct LongCode {
        let code: Int
        let length: Int
        let symbol: Int
    }

    /// The next symbol, or -1 for bits no code holds. A code longer than `rootBits` plus its second
    /// table's width never occurs, since the second table is as wide as its longest code.
    @inline(__always)
    func read(_ reader: inout VC1BitReader) -> Int {
        let entry = table[Int(reader.peek(rootBits))]
        if entry >= 0 {
            reader.skip(Int(entry & 0xFF))
            return Int(entry >> 8)
        }
        guard entry != VC1Code.invalid else { return -1 }
        let second = -entry
        reader.skip(rootBits)
        let leaf = table[Int(second >> 8) + Int(reader.peek(Int(second & 0xFF)))]
        guard leaf >= 0 else { return -1 }
        reader.skip(Int(leaf & 0xFF))
        return Int(leaf >> 8)
    }
}
