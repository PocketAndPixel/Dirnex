import Foundation

@testable import DirnexCore

/// Photos made by hand for the metadata writers' tests (PLAN.md §M46 ▸ Slice 5): a TIFF block laid out
/// as a camera lays one out, a JPEG of any segments, and a HEIF of `ftyp`, `meta` and `mdat` as the
/// HEICs on the development Mac were. The values are made up.
enum PhotoTestWriter {
    enum Value {
        case ascii(String)
        case short(UInt16)
        case long(UInt32)
        case rationals([(UInt32, UInt32)])
        case undefined([UInt8])
        case bytes([UInt8])
        /// Bytes told as LONGs, in their own order whatever the block's, as old Photoshops wrote IPTC.
        case longs([UInt8])

        var type: UInt16 {
            switch self {
            case .bytes: 1
            case .ascii: 2
            case .short: 3
            case .long, .longs: 4
            case .rationals: 5
            case .undefined: 7
            }
        }

        func encoded(_ order: EXIFBlock.ByteOrder) -> (count: UInt32, bytes: [UInt8]) {
            switch self {
            case let .ascii(text):
                let bytes = Array(text.utf8) + [0]
                return (UInt32(bytes.count), bytes)
            case let .short(value): return (1, EXIFBlock.bytes(of: value, order))
            case let .long(value): return (1, EXIFBlock.bytes(of: value, order))
            case let .rationals(parts):
                return (UInt32(parts.count), parts.flatMap {
                    EXIFBlock.bytes(of: $0.0, order) + EXIFBlock.bytes(of: $0.1, order)
                })
            case let .longs(bytes): return (UInt32(bytes.count / 4), bytes)
            case let .undefined(bytes), let .bytes(bytes): return (UInt32(bytes.count), bytes)
            }
        }
    }

    typealias Entries = [(UInt16, Value)]

    // MARK: - TIFF

    /// A TIFF block: IFD0, then the EXIF, interoperability and GPS directories, then IFD1 and its
    /// thumbnail, each table followed by its values.
    struct TIFF {
        var order: EXIFBlock.ByteOrder = .bigEndian
        var primary: Entries = []
        var exif: Entries?
        var interoperability: Entries?
        var gps: Entries?
        var thumbnail: [UInt8]?

        func bytes() -> [UInt8] {
            var ifd0 = primary
            if exif != nil { ifd0.append((EXIFBlock.PointerTag.exif, .long(0))) }
            if gps != nil { ifd0.append((EXIFBlock.PointerTag.gps, .long(0))) }
            let exifDirectory = exif.map { entries in
                interoperability == nil ? entries : entries + [
                    (EXIFBlock.PointerTag.interoperability, .long(0))
                ]
            }
            let ifd1: Entries? = thumbnail.map { thumbnail in
                [(0x0103, .short(6)), (0x0201, .long(0)), (0x0202, .long(UInt32(thumbnail.count)))]
            }
            let directories: [(String, Entries)] = [
                ("0", ifd0), ("exif", exifDirectory), ("interop", interoperability), ("gps", gps),
                ("1", ifd1)
            ].compactMap { name, entries in entries.map { (name, $0) } }
            var starts: [String: Int] = [:]
            var offset = 8
            for (name, entries) in directories {
                starts[name] = offset
                offset += Self.size(of: entries, order)
            }
            let thumbnailStart = offset
            func resolved(_ tag: UInt16, _ value: Value) -> Value {
                switch tag {
                case EXIFBlock.PointerTag.exif: .long(UInt32(starts["exif"] ?? 0))
                case EXIFBlock.PointerTag.gps: .long(UInt32(starts["gps"] ?? 0))
                case EXIFBlock.PointerTag.interoperability: .long(UInt32(starts["interop"] ?? 0))
                case 0x0201 where thumbnail != nil: .long(UInt32(thumbnailStart))
                default: value
                }
            }
            var bytes: [UInt8] = (order == .bigEndian ? [0x4D, 0x4D] : [0x49, 0x49])
                + EXIFBlock.bytes(of: UInt16(42), order) + EXIFBlock.bytes(of: UInt32(8), order)
            for (name, entries) in directories {
                let next = name == "0" ? starts["1"] ?? 0 : 0
                bytes += Self.directory(
                    entries.map { ($0.0, resolved($0.0, $0.1)) },
                    at: bytes.count,
                    next: next,
                    order
                )
            }
            return bytes + (thumbnail ?? [])
        }

        static func size(of entries: Entries, _ order: EXIFBlock.ByteOrder) -> Int {
            6 + 12 * entries.count + entries.reduce(0) { total, entry in
                let count = entry.1.encoded(order).bytes.count
                return total + (count > 4 ? count + count % 2 : 0)
            }
        }

        /// A table at `start` and its values after it.
        static func directory(
            _ entries: Entries,
            at start: Int,
            next: Int,
            _ order: EXIFBlock.ByteOrder
        ) -> [UInt8] {
            let sorted = entries.sorted { $0.0 < $1.0 }
            var table = EXIFBlock.bytes(of: UInt16(sorted.count), order)
            var values: [UInt8] = []
            let valuesStart = start + 6 + 12 * sorted.count
            for (tag, value) in sorted {
                let (count, bytes) = value.encoded(order)
                table += EXIFBlock.bytes(of: tag, order) + EXIFBlock.bytes(of: value.type, order)
                    + EXIFBlock.bytes(of: count, order)
                if bytes.count <= 4 {
                    table += bytes + [UInt8](repeating: 0, count: 4 - bytes.count)
                } else {
                    table += EXIFBlock.bytes(of: UInt32(valuesStart + values.count), order)
                    values += bytes + (bytes.count.isMultiple(of: 2) ? [] : [0])
                }
            }
            return table + EXIFBlock.bytes(of: UInt32(next), order) + values
        }
    }

    /// A camera's block: its make, model, orientation, caption and artist, the dates, a maker note that
    /// points into the block from the block's start, an interoperability directory, a GPS record and a
    /// thumbnail.
    static func cameraTIFF(order: EXIFBlock.ByteOrder = .bigEndian, gps: Bool = true) -> TIFF {
        TIFF(
            order: order,
            primary: [
                (0x010F, .ascii("Example")), (0x0110, .ascii("Camera One")), (0x0112, .short(6)),
                (0x010E, .ascii("An old caption")), (0x013B, .ascii("Old Artist")),
                (0x0131, .ascii("1.0"))
            ],
            exif: [
                (0x829A, .rationals([(1, 125)])), (0x9000, .undefined(Array("0231".utf8))),
                (0x9003, .ascii("2020:01:02 03:04:05")), (0x9004, .ascii("2020:01:02 03:04:05")),
                (0x927C, .undefined(makerNote))
            ],
            interoperability: [(0x0001, .ascii("R98"))],
            gps: gps ? [
                (0x0000, .bytes([2, 3, 0, 0])), (0x0001, .ascii("N")),
                (0x0002, .rationals([(51, 1), (30, 1), (0, 1)])),
                (0x0003, .ascii("W")), (0x0004, .rationals([(0, 1), (7, 1), (39, 1)])),
                (0x0007, .rationals([(12, 1), (0, 1), (0, 1)])), (0x001D, .ascii("2020:01:02"))
            ] : nil,
            thumbnail: [0xFF, 0xD8, 0xFF, 0xDB] + Array(repeating: 0x5A, count: 40) + [0xFF, 0xD9]
        )
    }

    /// A maker note whose own directory points at its values by offsets from the TIFF block's start,
    /// which is why nothing before it may move.
    static let makerNote: [UInt8] = Array("NOTE".utf8) + [0x00, 0x01, 0x02, 0x03] + Array(
        repeating: 0xA7,
        count: 40
    )
}
