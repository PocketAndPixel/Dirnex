import Foundation

/// One PGS segment: what it is, and its bytes after the type and the length (docs/PGS-SUBTITLES.md ▸
/// Segments).
struct PGSSegment: Equatable, Sendable {
    enum Kind: UInt8, Sendable {
        case palette = 0x14
        case object = 0x15
        case composition = 0x16
        case window = 0x17
        case end = 0x80
    }

    let kind: Kind
    let body: [UInt8]

    /// The segments of a block, which holds a whole display set or a single segment of one. One whose
    /// length runs past the block ends the reading, and a type not known is passed over.
    static func segments(of block: Data) -> [PGSSegment] {
        let bytes = [UInt8](block)
        var found: [PGSSegment] = []
        var at = 0
        while at + 3 <= bytes.count {
            let end = at + 3 + (Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]))
            guard end <= bytes.count else { break }
            if let kind = Kind(rawValue: bytes[at]) {
                found.append(PGSSegment(kind: kind, body: Array(bytes[(at + 3)..<end])))
            }
            at = end
        }
        return found
    }
}

/// Reads a segment's big-endian numbers in order, each `nil` past the segment's end.
struct PGSByteReader {
    private let bytes: [UInt8]
    private(set) var position = 0

    init(_ bytes: [UInt8]) {
        self.bytes = bytes
    }

    var remaining: Int { bytes.count - position }

    mutating func number(_ count: Int) -> Int? {
        guard remaining >= count else { return nil }
        defer { position += count }
        return bytes[position..<(position + count)].reduce(0) { $0 << 8 | Int($1) }
    }

    mutating func skip(_ count: Int) {
        position = min(bytes.count, position + count)
    }

    /// Every byte not read yet.
    mutating func rest() -> ArraySlice<UInt8> {
        defer { position = bytes.count }
        return bytes[position...]
    }
}

/// What a display set shows: the frame, and the objects on it (docs/PGS-SUBTITLES.md ▸ The composition).
struct PGSComposition: Equatable, Sendable {
    /// One object placed on the frame.
    struct Placement: Equatable, Sendable {
        let object: Int
        let x: Int
        let y: Int
        /// The part of the object to show, or `nil` for the whole.
        var crop: Crop?
    }

    struct Crop: Equatable, Sendable {
        let x: Int
        let y: Int
        let width: Int
        let height: Int
    }

    let width: Int
    let height: Int
    /// The set's number, counting up from one set to the next.
    let number: Int
    /// Whether every palette and object sent before is dropped: an epoch starts, or could.
    let startsAfresh: Bool
    let palette: Int
    /// The objects shown; none clears the screen.
    let placements: [Placement]

    /// The most objects one set shows.
    static let objectLimit = 2

    /// The composition a segment carries, or `nil` for one cut short before its count of objects. An
    /// object cut short is left out, with those after it.
    init?(_ body: [UInt8]) {
        var reader = PGSByteReader(body)
        guard let width = reader.number(2), let height = reader.number(2), reader.number(1) != nil,
              let number = reader.number(2), let state = reader.number(1), reader.number(1) != nil,
              let palette = reader.number(1), let count = reader.number(1)
        else { return nil }
        var placements: [Placement] = []
        for _ in 0..<min(count, Self.objectLimit) {
            guard let object = reader.number(2), reader.number(1) != nil,
                  let flags = reader.number(1), let x = reader.number(2), let y = reader.number(2)
            else { break }
            var placement = Placement(object: object, x: x, y: y)
            if flags & 0x80 != 0 {
                guard let cropX = reader.number(2), let cropY = reader.number(2),
                      let cropWidth = reader.number(2), let cropHeight = reader.number(2)
                else { break }
                placement.crop = Crop(x: cropX, y: cropY, width: cropWidth, height: cropHeight)
            }
            placements.append(placement)
        }
        self.width = width
        self.height = height
        self.number = number
        startsAfresh = state >> 6 != 0
        self.palette = palette
        self.placements = placements
    }
}
