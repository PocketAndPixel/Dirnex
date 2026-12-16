import CryptoKit
import Foundation

/// IPTC's Information Interchange Model, the records Photoshop keeps in a JPEG's APP13 (PLAN.md §M46 ▸
/// Slice 5): a list of data sets, each a record, a number and a value. Record 2 holds what a person
/// wrote: 2:5 the title, 2:120 the caption, 2:25 each keyword, 2:80 each creator, 2:116 the copyright,
/// 2:55 and 2:60 the date and time it was made.
///
/// An edit replaces the data sets it names and keeps every other as it was read, byte for byte.
struct IPTCRecords: Equatable, Sendable {
    struct DataSet: Equatable, Sendable {
        let record: UInt8
        let number: UInt8
        let value: [UInt8]
        /// The data set as read, its header included, kept for one an edit leaves alone; `nil` for one
        /// the edit wrote.
        let stored: [UInt8]?

        var bytes: [UInt8] {
            if let stored { return stored }
            var header: [UInt8] = [0x1C, record, number]
            if value.count < 0x8000 {
                header += [UInt8(value.count >> 8), UInt8(value.count & 0xFF)]
            } else {
                // The extended form: the length's own length, then the length.
                header += [0x80, 0x04] + EXIFBlock.bytes(of: UInt32(value.count), .bigEndian)
            }
            return header + value
        }
    }

    enum Number {
        static let charset: UInt8 = 90
        static let title: UInt8 = 5
        static let keyword: UInt8 = 25
        static let dateCreated: UInt8 = 55
        static let timeCreated: UInt8 = 60
        static let digitalCreationDate: UInt8 = 62
        static let digitalCreationTime: UInt8 = 63
        static let byline: UInt8 = 80
        static let copyright: UInt8 = 116
        static let caption: UInt8 = 120
    }

    /// ISO 2022's escape for UTF-8, which 1:90 holds where the text is UTF-8.
    static let utf8Escape: [UInt8] = [0x1B, 0x25, 0x47]

    private(set) var dataSets: [DataSet]

    enum Failure: Error, Equatable {
        case damaged
    }

    init(_ bytes: [UInt8]) throws(Failure) {
        var sets: [DataSet] = []
        var offset = 0
        while offset < bytes.count {
            // Photoshop pads the block with zeros to an even length.
            if bytes[offset] == 0, bytes[offset...].allSatisfy({ $0 == 0 }) { break }
            guard bytes[offset] == 0x1C, offset + 5 <= bytes.count else { throw .damaged }
            var length = Int(bytes[offset + 3]) << 8 | Int(bytes[offset + 4])
            var start = offset + 5
            if length & 0x8000 != 0 {
                let size = length & 0x7FFF
                guard size <= 4, start + size <= bytes.count else { throw .damaged }
                length = bytes[start..<(start + size)].reduce(0) { $0 << 8 | Int($1) }
                start += size
            }
            guard length <= bytes.count - start else { throw .damaged }
            sets.append(DataSet(
                record: bytes[offset + 1],
                number: bytes[offset + 2],
                value: Array(bytes[start..<(start + length)]),
                stored: Array(bytes[offset..<(start + length)])
            ))
            offset = start + length
        }
        dataSets = sets
    }

    var bytes: [UInt8] {
        dataSets.flatMap(\.bytes)
    }

    /// Whether 1:90 says the text is UTF-8.
    var isUTF8: Bool {
        dataSets.contains { $0.record == 1 && $0.number == Number.charset && $0.value == Self.utf8Escape }
    }

    func contains(_ number: UInt8) -> Bool {
        dataSets.contains { $0.record == 2 && $0.number == number }
    }

    /// The texts of every 2:`number`, as UTF-8 where 1:90 says so, else Latin-1.
    func texts(_ number: UInt8) -> [String] {
        dataSets.filter { $0.record == 2 && $0.number == number }.compactMap { set in
            isUTF8 ? String(bytes: set.value, encoding: .utf8) : String(
                bytes: set.value,
                encoding: .isoLatin1
            )
        }
    }

    /// Replaces every 2:`number` with one data set a value, where the first stood or else in number
    /// order; no values removes them.
    ///
    /// Text that is not ASCII is written as UTF-8, and where 1:90 said nothing the block is marked UTF-8
    /// and every other text in record 2 read as Latin-1 and written again as UTF-8, so it still says what
    /// it said.
    mutating func set(_ values: [String], number: UInt8) {
        if !isUTF8, values.contains(where: { !$0.allSatisfy(\.isASCII) }) { markUTF8() }
        let firstIndex = dataSets.firstIndex { $0.record == 2 && $0.number == number }
        dataSets.removeAll { $0.record == 2 && $0.number == number }
        let encoded = values.map { value in
            DataSet(
                record: 2,
                number: number,
                value: isUTF8 ? Array(value.utf8) : Self.latin1(value),
                stored: nil
            )
        }
        let index = firstIndex.map { min($0, dataSets.count) } ?? dataSets.firstIndex {
            $0.record > 2 || ($0.record == 2 && $0.number > number)
        } ?? dataSets.count
        dataSets.insert(contentsOf: encoded, at: index)
    }

    private mutating func markUTF8() {
        dataSets = dataSets.map { set in
            guard set.record == 2, !Self.binaryNumbers.contains(set.number),
                  !set.value.allSatisfy({ $0 < 0x80 }),
                  let text = String(bytes: set.value, encoding: .isoLatin1)
            else { return set }
            return DataSet(record: 2, number: set.number, value: Array(text.utf8), stored: nil)
        }
        dataSets.removeAll { $0.record == 1 && $0.number == Number.charset }
        let marker = DataSet(record: 1, number: Number.charset, value: Self.utf8Escape, stored: nil)
        let index = dataSets.firstIndex { $0.record > 1 || (
            $0.record == 1 && $0.number > Number.charset
        ) }
        dataSets.insert(marker, at: index ?? dataSets.count)
    }

    /// Record 2's data sets that hold bytes rather than text: the record's version and the preview.
    private static let binaryNumbers: Set<UInt8> = [0, 200, 201, 202]

    /// Latin-1 where the text is ASCII, which is the only case this is called for.
    private static func latin1(_ text: String) -> [UInt8] {
        Array(text.data(using: .isoLatin1) ?? Data(text.utf8))
    }

    /// The MD5 Photoshop keeps beside the records (`8BIM 0x0425`), which says whether they still agree
    /// with the XMP: where it matches, ImageIO prefers XMP; where it does not, the records win over
    /// everything, EXIF's date included (probed 2026-12-16).
    static func digest(_ bytes: [UInt8]) -> [UInt8] {
        Array(Insecure.MD5.hash(data: bytes))
    }
}

/// The resources of a Photoshop APP13 (PLAN.md §M46 ▸ Slice 5): after "Photoshop 3.0", a list of
/// `8BIM` blocks, each an identifier, a name and its data, padded to even lengths. 0x0404 holds the
/// IPTC records and 0x0425 their digest.
struct PhotoshopResources: Equatable, Sendable {
    static let header = Array("Photoshop 3.0\0".utf8)

    struct Resource: Equatable, Sendable {
        /// "8BIM" mostly.
        let signature: [UInt8]
        let id: UInt16
        /// The Pascal string with its length byte and its padding, as stored.
        let name: [UInt8]
        var data: [UInt8]

        var bytes: [UInt8] {
            let size = EXIFBlock.bytes(of: UInt32(data.count), .bigEndian)
            return signature + EXIFBlock.bytes(of: id, .bigEndian) + name + size + data
                + (data.count.isMultiple(of: 2) ? [] : [0])
        }
    }

    enum ResourceID {
        static let iptc: UInt16 = 0x0404
        static let iptcDigest: UInt16 = 0x0425
    }

    var resources: [Resource]
    /// What followed the last resource that read, kept as it was.
    let trailing: [UInt8]

    /// Reads an APP13's payload, `nil` for one that is not Photoshop's.
    init?(payload: [UInt8]) {
        guard payload.starts(with: Self.header) else { return nil }
        var offset = Self.header.count
        var found: [Resource] = []
        while offset + 12 <= payload.count {
            let signature = Array(payload[offset..<(offset + 4)])
            guard signature.allSatisfy({ (0x20...0x7E).contains($0) }) else { break }
            let id = EXIFBlock.uint16(payload, at: offset + 4, .bigEndian)
            let nameLength = Int(payload[offset + 6])
            let nameSize = (nameLength + 1).isMultiple(of: 2) ? nameLength + 1 : nameLength + 2
            let sizeAt = offset + 6 + nameSize
            guard sizeAt + 4 <= payload.count else { break }
            let size = Int(EXIFBlock.uint32(payload, at: sizeAt, .bigEndian))
            guard size <= payload.count - sizeAt - 4 else { break }
            let data = Array(payload[(sizeAt + 4)..<(sizeAt + 4 + size)])
            found.append(Resource(
                signature: signature,
                id: id,
                name: Array(payload[(offset + 6)..<sizeAt]),
                data: data
            ))
            offset = sizeAt + 4 + size + (size.isMultiple(of: 2) ? 0 : 1)
        }
        resources = found
        trailing = offset < payload.count ? Array(payload[offset...]) : []
    }

    var payload: [UInt8] {
        Self.header + resources.flatMap(\.bytes) + trailing
    }

    func data(_ id: UInt16) -> [UInt8]? {
        resources.first { $0.id == id }?.data
    }

    mutating func setData(_ data: [UInt8], for id: UInt16) {
        guard let index = resources.firstIndex(where: { $0.id == id }) else { return }
        resources[index].data = data
    }
}
