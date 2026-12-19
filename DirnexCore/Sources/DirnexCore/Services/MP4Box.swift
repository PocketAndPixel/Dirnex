import Foundation

/// One box of an MP4 or a MOV, QuickTime's atom: a type of four characters and the bytes it holds
/// (PLAN.md §M45 ▸ Slice 6).
struct MP4Box: Equatable, Sendable {
    let type: String
    /// Where its contents are in the file, its header left out and cut at the end of what holds it.
    let body: Range<UInt64>
}

/// Walks a file's boxes, reading their headers and nothing between them, through one small window.
///
/// A film's header is megabytes of sample tables, 3.5 to 5.3 of them in the four films on Oleg's share,
/// and the walk steps over every one it is not asked for.
struct MP4BoxReader {
    private let source: any RandomAccessByteSource
    private var window = Data()
    private var windowStart: UInt64 = 0

    /// The bytes read around each header, which hold the small boxes after it too.
    private static let windowSize = 4096
    /// The most boxes read in one place, past which the file is nonsense.
    private static let boxLimit = 10000
    /// The most of one box's body read, above the largest sample table a film's text track has.
    static let bodyLimit: UInt64 = 64 * 1024 * 1024

    init(source: any RandomAccessByteSource) {
        self.source = source
    }

    /// The boxes in `range`, in order. The walk ends at the first that is not one: a size smaller than
    /// its own header, which QuickTime also writes as four zero bytes after a user data list.
    mutating func boxes(in range: Range<UInt64>) throws -> [MP4Box] {
        var found: [MP4Box] = []
        var offset = range.lowerBound
        while offset < range.upperBound, range.upperBound - offset >= 8, found.count < Self.boxLimit {
            let header = try bytes(at: offset, count: 16)
            guard header.count >= 8 else { break }
            var size = UInt64(MP4Bytes.uint32(header, at: 0))
            var headerSize: UInt64 = 8
            if size == 1 {
                guard header.count == 16 else { break }
                size = MP4Bytes.uint64(header, at: 8)
                headerSize = 16
            } else if size == 0 {
                // To the end of what holds it: an `mdat` written as it was recorded.
                size = range.upperBound - offset
            }
            guard size >= headerSize else { break }
            let end = offset.addingReportingOverflow(size)
            let limit = end.overflow ? range.upperBound : min(end.partialValue, range.upperBound)
            guard offset + headerSize <= limit else { break }
            found.append(MP4Box(
                type: MP4Bytes.fourCC(header, at: 4),
                body: offset + headerSize..<limit
            ))
            offset = limit
        }
        return found
    }

    /// The first box at `path` under `range`, `["mdia", "mdhd"]`, or `nil` when a step of it is missing.
    mutating func box(_ path: [String], in range: Range<UInt64>) throws -> MP4Box? {
        var range = range
        var found: MP4Box?
        for type in path {
            found = try boxes(in: range).first { $0.type == type }
            guard let found else { return nil }
            range = found.body
        }
        return found
    }

    /// What `box` holds, no more than `bodyLimit`; `nil` for a larger one.
    mutating func body(_ box: MP4Box) throws -> Data? {
        let count = box.body.upperBound - box.body.lowerBound
        guard count <= Self.bodyLimit else { return nil }
        return try bytes(at: box.body.lowerBound, count: Int(count))
    }

    /// What the box at `path` under `range` holds.
    mutating func body(_ path: [String], in range: Range<UInt64>) throws -> Data? {
        try box(path, in: range).flatMap { try body($0) }
    }

    /// The first `count` bytes of what `box` holds, or fewer where it is shorter: the counts at the
    /// head of a sample table, without the table.
    mutating func prefix(of box: MP4Box, count: Int) throws -> Data {
        let available = box.body.upperBound - box.body.lowerBound
        return try bytes(at: box.body.lowerBound, count: Int(min(UInt64(count), available)))
    }

    /// Up to `count` bytes at `offset`, out of the window when it holds them all.
    private mutating func bytes(at offset: UInt64, count: Int) throws -> Data {
        guard count <= Self.windowSize else { return try source.read(at: offset, count: count) }
        let end = windowStart + UInt64(window.count)
        if offset < windowStart || offset + UInt64(count) > end {
            window = try source.read(at: offset, count: Self.windowSize)
            windowStart = offset
        }
        let start = window.startIndex + Int(offset - windowStart)
        return Data(window[start..<min(start + count, window.endIndex)])
    }
}

/// Big-endian values at a byte index into `Data`, whatever its start index, as MP4 stores them; zero
/// past its end.
enum MP4Bytes {
    static func uint8(_ data: Data, at index: Int) -> UInt8 {
        let place = data.startIndex + index
        return index >= 0 && place < data.endIndex ? data[place] : 0
    }

    static func uint16(_ data: Data, at index: Int) -> UInt16 {
        UInt16(uint8(data, at: index)) << 8 | UInt16(uint8(data, at: index + 1))
    }

    static func uint32(_ data: Data, at index: Int) -> UInt32 {
        UInt32(uint16(data, at: index)) << 16 | UInt32(uint16(data, at: index + 2))
    }

    static func uint64(_ data: Data, at index: Int) -> UInt64 {
        UInt64(uint32(data, at: index)) << 32 | UInt64(uint32(data, at: index + 4))
    }

    /// Four bytes as text, each byte its own character, as `RIFFBytes.fourCC` reads them: QuickTime's
    /// own types start with `©`, outside ASCII.
    static func fourCC(_ data: Data, at index: Int) -> String {
        RIFFBytes.fourCC(data, at: index)
    }
}
