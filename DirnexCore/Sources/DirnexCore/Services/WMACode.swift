import Foundation

/// The WMA decoder's fixed tables (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Tables), numbers taken from FFmpeg by
/// `scripts/generate_wma_tables.py` into `WMATables.swift` and `WMACoefficientTables0`–`2` (NOTICE).
enum WMATables {}

/// Why a WMA packet does not decode.
public enum WMAError: Error, Equatable, Sendable {
    /// The format is not one the decoder plays: another codec, or a rate, channel count or bit rate it
    /// refuses.
    case unsupported(String)
    /// The bits break a rule (docs/WINDOWS-MEDIA.md ▸ WMA), named.
    case invalid(String)
}

/// A WMA packet's bits, read from the top of each byte down. Past `limit`, reads give zeros, as
/// FFmpeg's reader does from the padding after a packet.
struct WMABitReader {
    /// The bytes, followed by eight zeros so that a read near the end needs no check.
    private let bytes: [UInt8]
    let limit: Int
    private(set) var position = 0

    /// `bytes` up to `limit` bits, the whole of them when `nil`. Any bits after the limit are cleared.
    init(_ bytes: [UInt8], limit: Int? = nil) {
        let limit = min(limit ?? bytes.count * 8, bytes.count * 8)
        var padded = Array(bytes.prefix((limit + 7) / 8))
        if limit % 8 != 0 { padded[padded.count - 1] &= UInt8(0xFF << (8 - limit % 8) & 0xFF) }
        padded += [UInt8](repeating: 0, count: 8)
        self.bytes = padded
        self.limit = limit
    }

    var left: Int { limit - position }

    /// The next `count` bits, up to 32, without moving on.
    func peek(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let index = min(position, limit) >> 3
        let window = UInt64(bytes[index]) << 32 | UInt64(bytes[index + 1]) << 24
            | UInt64(bytes[index + 2]) << 16 | UInt64(bytes[index + 3]) << 8 | UInt64(
                bytes[index + 4]
            )
        let shift = 40 - (min(position, limit) & 7) - count
        return Int(truncatingIfNeeded: window >> UInt64(shift)) & (1 << count - 1)
    }

    mutating func skip(_ count: Int) {
        position += count
    }

    /// The next `count` bits, up to 32, as an unsigned value.
    mutating func read(_ count: Int) -> Int {
        let value = peek(count)
        position += count
        return value
    }

    mutating func bit() -> Bool {
        read(1) == 1
    }

    /// Move on to the next whole byte.
    mutating func align() {
        position = (position + 7) & ~7
    }
}

/// One of WMA's Huffman codes, as a lookup table: the next `rootBits` bits index a root, whose entry is
/// either a symbol and its length or the place and width of a second table for the longer codes.
struct WMACode: Sendable {
    /// Above 0, a symbol: `symbol << 8 | length`. Below 0, a second table: `-(offset << 8 | width)`.
    /// 0, a code the book does not hold, which a complete code has none of.
    private let table: [Int32]
    private let rootBits: Int

    /// One symbol's code, `length` bits long.
    private struct Entry {
        let code: Int
        let length: Int
        let symbol: Int
    }

    /// The code from its entries, each `code | length << 24`, the symbols numbered in order.
    init(packed: [UInt32], rootBits: Int) {
        let entries = packed.enumerated().map { symbol, entry in
            Entry(code: Int(entry & 0xFFFFFF), length: Int(entry >> 24), symbol: symbol)
        }
        self.init(entries: entries, rootBits: rootBits)
    }

    /// The code from (symbol, length) pairs listed in the order of their codes: the first takes the
    /// code of all zeros at its length, each next one the code after the one before, at its own
    /// length (docs/WINDOWS-MEDIA.md ▸ Tables, the high-gain code).
    init(orderedLengths pairs: [(symbol: Int, length: Int)], rootBits: Int) {
        var next: UInt64 = 0
        var entries: [Entry] = []
        for pair in pairs {
            let code = Int(next >> UInt64(32 - pair.length))
            entries.append(Entry(code: code, length: pair.length, symbol: pair.symbol))
            next += 1 << UInt64(32 - pair.length)
        }
        self.init(entries: entries, rootBits: rootBits)
    }

    private init(entries: [Entry], rootBits: Int) {
        var table = [Int32](repeating: 0, count: 1 << rootBits)
        var long: [Int: [Entry]] = [:]
        for entry in entries {
            if entry.length <= rootBits {
                let spread = rootBits - entry.length
                let start = entry.code << spread
                for index in start..<start + (1 << spread) {
                    table[index] = Int32(entry.symbol << 8 | entry.length)
                }
            } else {
                long[entry.code >> (entry.length - rootBits), default: []].append(entry)
            }
        }
        for prefix in long.keys.sorted() {
            let group = long[prefix]!
            let width = group.map(\.length).max()! - rootBits
            let offset = table.count
            table += [Int32](repeating: 0, count: 1 << width)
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
        self.table = table
        self.rootBits = rootBits
    }

    /// The next symbol, or -1 for bits no code holds, as FFmpeg's reader gives.
    func read(_ reader: inout WMABitReader) -> Int {
        let entry = table[reader.peek(rootBits)]
        if entry > 0 {
            reader.skip(Int(entry & 0xFF))
            return Int(entry >> 8)
        }
        guard entry < 0 else { return -1 }
        let second = -entry
        reader.skip(rootBits)
        let leaf = table[Int(second >> 8) + reader.peek(Int(second & 0xFF))]
        guard leaf > 0 else { return -1 }
        reader.skip(Int(leaf & 0xFF))
        return Int(leaf >> 8)
    }
}

extension WMACode {
    /// The exponent steps' code, AAC's scale factor code, symbol less 60 the step.
    static let scale = WMACode(packed: WMATables.scaleCode, rootBits: 8)

    /// The noise bands' gain steps, symbol less 18 the step.
    static let highGain = WMACode(
        orderedLengths: WMATables.highGainCode.map { (Int($0 >> 8), Int($0 & 0xFF)) },
        rootBits: 9
    )

    /// The six coefficient codes, in the order the pairs name them.
    static let coefficients: [WMACode] = [
        WMATables.coefficientCode0, WMATables.coefficientCode1, WMATables.coefficientCode2,
        WMATables.coefficientCode3, WMATables.coefficientCode4, WMATables.coefficientCode5
    ].map { WMACode(packed: $0, rootBits: 9) }

    /// Each coefficient code's symbols from 2 on, as (run, level): symbol `s` is entry `s`, with
    /// entries 0 and 1, the escape and the end, unused.
    static let runsAndLevels: [[(run: Int, level: Float)]] = [
        WMATables.coefficientRuns0, WMATables.coefficientRuns1, WMATables.coefficientRuns2,
        WMATables.coefficientRuns3, WMATables.coefficientRuns4, WMATables.coefficientRuns5
    ].map { counts in
        var entries: [(run: Int, level: Float)] = [(0, 0), (0, 0)]
        for (index, count) in counts.enumerated() {
            for run in 0..<Int(count) { entries.append((run, Float(index + 1))) }
        }
        return entries
    }
}
