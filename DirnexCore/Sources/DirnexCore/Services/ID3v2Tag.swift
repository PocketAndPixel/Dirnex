import Foundation

/// An ID3v2 tag, versions 2.2 to 2.4, at the head of an MP3 (PLAN.md §M46 ▸ Slice 2): its frames, each
/// a four-character name and its bytes.
///
/// **The walk reads frame headers and skips what it does not show**, so a cover of megabytes costs a
/// few bytes of its head. The exception is a tag written unsynchronised as a whole, a 2.2 or 2.3 habit
/// in which every frame's size counts the bytes as they were before a zero went in after each `FF`:
/// that tag is read whole and put back first. None of the share's 41 tags is (39 are 2.3 and two 2.4,
/// probed 2026-12-16), and the case is pinned by tests.
///
/// A 2.2 frame's three-character name is given as 2.3's (`TT2` as `TIT2`), so one table reads both. A
/// compressed or encrypted frame is skipped.
struct ID3v2Tag: Sendable {
    /// One frame, its body located rather than read.
    struct Frame: Equatable, Sendable {
        /// `TIT2`, `APIC`, `TXXX`.
        let id: String
        /// Where its body is: in the file, or in the resynchronised tag for one read whole.
        let body: Range<Int>
        /// Whether the body itself is unsynchronised, as a 2.4 frame flags it.
        let isUnsynchronised: Bool
    }

    /// 2, 3 or 4.
    let version: Int
    let frames: [Frame]
    /// Where the tag's body starts in the file, after its header.
    let bodyStart: UInt64
    /// The tag's body put back together, for a tag unsynchronised as a whole; `nil` for any other,
    /// whose frames are read from the file.
    private let resynchronisedBody: Data?
    /// For a tag read whole, where each zero taken out of it was, counted in the body as stored.
    private let removedZeros: [Int]
    private let source: any RandomAccessByteSource

    /// The most of a tag read whole, past which a tag unsynchronised as a whole is not read.
    private static let wholeTagLimit = 64 * 1024 * 1024
    /// The most frames read, far past any real tag.
    private static let frameLimit = 4096

    /// The length of the tag at `offset` of `source`, header, body and footer, or `nil` when none starts
    /// there.
    static func length(at offset: UInt64, in source: any RandomAccessByteSource) throws -> UInt64? {
        guard let header = try header(at: offset, in: source) else { return nil }
        return 10 + UInt64(header.size) + (header.hasFooter ? 10 : 0)
    }

    /// A tag's first ten bytes: "ID3", a version from 2 to 4, flags, and the body's size in four bytes
    /// of seven bits.
    private struct Header {
        let version: Int
        let flags: UInt8
        let size: Int

        /// Whether a footer follows the body, which only 2.4 has.
        var hasFooter: Bool {
            version == 4 && flags & 0x10 != 0
        }
    }

    private static func header(at offset: UInt64, in source: any RandomAccessByteSource) throws -> Header? {
        let bytes = try [UInt8](source.read(at: offset, count: 10))
        guard bytes.count == 10, bytes.starts(with: Array("ID3".utf8)), (2...4).contains(bytes[3]),
              bytes[4] != 0xFF, bytes[6..<10].allSatisfy({ $0 < 0x80 })
        else { return nil }
        return Header(version: Int(bytes[3]), flags: bytes[5], size: synchsafe(bytes[6..<10]))
    }

    /// The tag at `offset` of `source`, or `nil` where none starts, or where its flags say a 2.2 tag is
    /// compressed, which that version never defined.
    init?(source: any RandomAccessByteSource, at offset: UInt64 = 0) throws {
        guard let header = try Self.header(at: offset, in: source) else { return nil }
        version = header.version
        if version == 2, header.flags & 0x40 != 0 { return nil }
        bodyStart = offset + 10
        self.source = source
        let size = Int(
            min(
                UInt64(header.size),
                source.length.subtractingReportingOverflow(bodyStart).partialValue
            )
        )
        var reader = BodyReader(source: source, start: bodyStart)
        if header.flags & 0x80 != 0, version < 4 {
            guard size <= Self.wholeTagLimit else { return nil }
            let stored = try source.read(at: bodyStart, count: size)
            let (body, removed) = Self.resynchronise(stored)
            resynchronisedBody = body
            removedZeros = removed
            reader.memory = body
        } else {
            resynchronisedBody = nil
            removedZeros = []
        }
        let end = reader.memory?.count ?? size
        let start = try Self.extendedHeaderLength(
            version: version,
            flags: header.flags,
            reader: reader
        )
        frames = try Self.frames(version: version, from: start, to: end, reader: reader)
    }

    /// Bytes of the extended header after the tag's header, which only says what the frames do not
    /// need: 2.3 counts the bytes after its size, 2.4 counts its size too, in seven-bit bytes.
    private static func extendedHeaderLength(version: Int, flags: UInt8, reader: BodyReader) throws -> Int {
        guard version >= 3, flags & 0x40 != 0 else { return 0 }
        let bytes = try [UInt8](reader.bytes(at: 0, count: 4))
        guard bytes.count == 4 else { return 0 }
        return version == 3 ? 4 + Int(MP4Bytes.uint32(Data(bytes), at: 0)) : synchsafe(bytes[0..<4])
    }

    // MARK: - Frames

    /// The frames from `start` to `end` of the body, up to the padding.
    private static func frames(version: Int, from start: Int, to end: Int, reader: BodyReader) throws -> [
        Frame
    ] {
        let headerLength = version == 2 ? 6 : 10
        var frames: [Frame] = []
        var cursor = start
        while cursor + headerLength <= end, frames.count < frameLimit {
            let head = try [UInt8](reader.bytes(at: cursor, count: headerLength))
            guard head.count == headerLength, isFrameName(head.prefix(version == 2 ? 3 : 4)) else { break }
            let size = frameSize(head, version: version, at: cursor, end: end, reader: reader)
            let bodyStart = cursor + headerLength
            guard size >= 0, size <= end - bodyStart else { break }
            cursor = bodyStart + size
            let name = String(bytes: head.prefix(version == 2 ? 3 : 4), encoding: .ascii) ?? ""
            let id = version == 2 ? (version2Names[name] ?? name) : name
            guard let body = frameBody(head, version: version, body: bodyStart..<cursor) else { continue }
            frames.append(Frame(
                id: id,
                body: body,
                isUnsynchronised: version == 4 && head[9] & 0x02 != 0
            ))
        }
        return frames
    }

    /// A frame's size. 2.4 writes it in seven-bit bytes, and iTunes wrote 2.4 tags with plain sizes for
    /// years, so a size that only makes sense read plainly is read that way: the next frame must start
    /// where it says, or the padding or the end.
    private static func frameSize(
        _ head: [UInt8],
        version: Int,
        at cursor: Int,
        end: Int,
        reader: BodyReader
    ) -> Int {
        switch version {
        case 2:
            return Int(head[3]) << 16 | Int(head[4]) << 8 | Int(head[5])
        case 3:
            return Int(MP4Bytes.uint32(Data(head), at: 4))
        default:
            let plain = Int(MP4Bytes.uint32(Data(head), at: 4))
            guard head[4..<8].allSatisfy({ $0 < 0x80 }) else { return plain }
            let safe = synchsafe(head[4..<8])
            guard safe != plain, !isFrameBoundary(cursor + 10 + safe, end: end, reader: reader),
                  isFrameBoundary(cursor + 10 + plain, end: end, reader: reader)
            else { return safe }
            return plain
        }
    }

    /// Whether a frame, the padding or the end of the tag starts at `position`.
    private static func isFrameBoundary(_ position: Int, end: Int, reader: BodyReader) -> Bool {
        if position == end { return true }
        guard position < end, let next = try? [UInt8](reader.bytes(at: position, count: 4)), next.count == 4
        else { return false }
        return next[0] == 0 || isFrameName(next[...])
    }

    /// The part of a frame's bytes that is its content: after the extra bytes its flags announce, or
    /// `nil` for a compressed or encrypted frame, which is not read.
    private static func frameBody(_ head: [UInt8], version: Int, body: Range<Int>) -> Range<Int>? {
        guard version >= 3 else { return body }
        let flags = head[9]
        var skip = 0
        if version == 3 {
            guard flags & 0xC0 == 0 else { return nil }
            if flags & 0x20 != 0 { skip += 1 }
        } else {
            guard flags & 0x0C == 0 else { return nil }
            if flags & 0x40 != 0 { skip += 1 }
            if flags & 0x01 != 0 { skip += 4 }
        }
        return skip <= body.count ? body.lowerBound + skip..<body.upperBound : nil
    }

    /// Whether `bytes` are a frame's name: upper-case letters and digits.
    private static func isFrameName(_ bytes: ArraySlice<UInt8>) -> Bool {
        !bytes.isEmpty && bytes.allSatisfy { (0x41...0x5A).contains($0) || (0x30...0x39).contains($0) }
    }

    /// The four bytes of seven bits each that ID3 writes its sizes in.
    static func synchsafe(_ bytes: ArraySlice<UInt8>) -> Int {
        bytes.reduce(0) { $0 << 7 | Int($1 & 0x7F) }
    }

    // MARK: - Reading a frame

    /// Up to `limit` bytes of `frame`'s body, resynchronised.
    func content(of frame: Frame, limit: Int = .max) throws -> Data {
        let count = min(frame.body.count, limit)
        let stored = try storedBytes(at: frame.body.lowerBound, count: count)
        return frame.isUnsynchronised ? Self.resynchronised(stored) : stored
    }

    /// Where in the file the bytes of `frame` from `offset` on are, `offset` counted in its content as
    /// put back together, for a picture read later (`MediaPicture`).
    func fileLocation(of frame: Frame, from offset: Int) throws -> (
        Range<UInt64>,
        isUnsynchronised: Bool
    ) {
        if frame.isUnsynchronised {
            let stored = try storedBytes(at: frame.body.lowerBound, count: frame.body.count)
            let removed = Self.resynchronise(stored).removed
            let start = frame.body.lowerBound + Self.storedIndex(offset, removed: removed)
            return (bodyStart + UInt64(start)..<bodyStart + UInt64(frame.body.upperBound), true)
        }
        guard resynchronisedBody != nil else {
            return (
                bodyStart + UInt64(frame.body.lowerBound + offset)..<bodyStart + UInt64(
                    frame.body.upperBound
                ),
                false
            )
        }
        let start = Self.storedIndex(frame.body.lowerBound + offset, removed: removedZeros)
        let end = Self.storedIndex(frame.body.upperBound, removed: removedZeros)
        return (bodyStart + UInt64(start)..<bodyStart + UInt64(end), true)
    }

    private func storedBytes(at offset: Int, count: Int) throws -> Data {
        if let resynchronisedBody {
            let start = resynchronisedBody.startIndex + min(offset, resynchronisedBody.count)
            return resynchronisedBody[start..<min(start + count, resynchronisedBody.endIndex)]
        }
        return try source.read(at: bodyStart + UInt64(offset), count: count)
    }

    // MARK: - Unsynchronisation

    /// `stored` with the zero after every `FF` taken out.
    static func resynchronised(_ stored: Data) -> Data {
        resynchronise(stored).body
    }

    /// `stored` put back, and where each zero taken out was in it.
    static func resynchronise(_ stored: Data) -> (body: Data, removed: [Int]) {
        var body = Data(capacity: stored.count)
        var removed: [Int] = []
        var previous: UInt8 = 0
        for (index, byte) in stored.enumerated() {
            if previous == 0xFF, byte == 0 {
                removed.append(index)
                previous = 0
                continue
            }
            body.append(byte)
            previous = byte
        }
        return (body, removed)
    }

    /// Where byte `index` of a body put back was in the body as stored: past every zero taken out before
    /// it. The `k`th zero removed, at stored index `removed[k]`, stood before put-back index
    /// `removed[k] - k`.
    static func storedIndex(_ index: Int, removed: [Int]) -> Int {
        var low = 0
        var high = removed.count
        while low < high {
            let middle = (low + high) / 2
            if removed[middle] - middle <= index { low = middle + 1 } else { high = middle }
        }
        return index + low
    }
}

/// Reads a tag's body from the file, or from memory for a tag read whole.
private struct BodyReader {
    let source: any RandomAccessByteSource
    let start: UInt64
    var memory: Data?

    func bytes(at offset: Int, count: Int) throws -> Data {
        if let memory {
            let begin = memory.startIndex + min(offset, memory.count)
            return memory[begin..<min(begin + count, memory.endIndex)]
        }
        return try source.read(at: start + UInt64(offset), count: count)
    }
}
