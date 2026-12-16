import Foundation

/// An MP4's or a MOV's tags, in whichever of its three forms the file keeps them (PLAN.md §M46 ▸
/// Slice 2):
///
/// - **iTunes' items**, `moov/udta/meta/ilst`, each a box named for its field (`©nam`, `trkn`, `covr`)
///   holding `data` boxes, or a freeform `----` box naming itself. What an M4A and FFmpeg's MP4s carry.
/// - **QuickTime's keyed items**, `moov/meta` with a `keys` box, whose `ilst` items are numbered into
///   the keys ("com.apple.quicktime.make"). What an iPhone writes.
/// - **QuickTime's old text atoms**, `moov/udta/©nam` and the like, each holding strings counted and
///   tagged with a language. What older MOVs, and FFmpeg's, carry.
///
/// On the development Mac and its share 13 of 23 films carried the first, 2 the second (probed
/// 2026-12-15), and no M4A was found to hold any to (2026-12-16), so the items are held to FFmpeg's
/// and to AVFoundation's reading of fixtures made for the purpose.
struct MP4Metadata {
    private(set) var builder = MediaTagsBuilder()
    /// `©too`, the program that wrote the file ("Lavf61.7.100"), or `©enc` where there is no `©too`, as
    /// in a film NCH's Prism wrote, on the development Mac. FFmpeg reads both as the encoder.
    private(set) var encoder: String?
    private var encodedBy: String?

    /// iTunes' items that fill `MediaTags`' fields, `©nam` and its kin. `trkn`, `disk` and `gnre` are
    /// numbers and are read apart.
    static let fields: [String: MediaTagsBuilder.Field] = [
        "©nam": .title, "©ART": .artist, "©alb": .album, "aART": .albumArtist, "©day": .date,
        "©gen": .genre, "©wrt": .composer, "©cmt": .comment, "cprt": .copyright, "©cpy": .copyright
    ]

    /// Mp3tag's names for the items people write besides, the names a FLAC file's comments use.
    private static let names: [String: String] = [
        "©lyr": "UNSYNCEDLYRICS", "©grp": "CONTENTGROUP", "tmpo": "BPM", "cpil": "COMPILATION",
        "pgap": "ITUNESGAPLESS", "soal": "ALBUMSORT", "soar": "ARTISTSORT", "sonm": "TITLESORT",
        "soaa": "ALBUMARTISTSORT", "soco": "COMPOSERSORT", "desc": "DESCRIPTION",
        "©st3": "SUBTITLE",
        "©mvn": "MOVEMENTNAME", "©wrk": "WORK", "stik": "ITUNESMEDIATYPE"
    ]

    /// QuickTime's keys that fill a field.
    static let keyedFields: [String: MediaTagsBuilder.Field] = [
        "com.apple.quicktime.title": .title, "com.apple.quicktime.artist": .artist,
        "com.apple.quicktime.author": .artist, "com.apple.quicktime.album": .album,
        "com.apple.quicktime.genre": .genre, "com.apple.quicktime.comment": .comment,
        "com.apple.quicktime.copyright": .copyright, "com.apple.quicktime.publisher": .publisher,
        "com.apple.quicktime.composer": .composer, "com.apple.quicktime.year": .date
    ]

    /// The largest item read for its text.
    private static let textLimit: UInt64 = 1024 * 1024

    /// No tags yet: what an editor reads one item into (PLAN.md §M46 ▸ Slice 6).
    init() {}

    /// The tags in `movie`, a `moov` box's children.
    init(movie: [MP4Box], reader: inout MP4BoxReader) throws {
        if let userData = movie.first(where: { $0.type == "udta" }) {
            let children = try reader.boxes(in: userData.body)
            for child in children where child.type.first == "©" {
                try readOldText(child, reader: &reader)
            }
            if let meta = children.first(where: { $0.type == "meta" }) {
                try readMeta(meta, reader: &reader)
            }
        }
        if let meta = movie.first(where: { $0.type == "meta" }) {
            try readMeta(meta, reader: &reader)
        }
        if encoder == nil {
            encoder = encodedBy
        } else if let encodedBy {
            builder.add(encodedBy, name: "ENCODEDBY", field: nil)
        }
    }

    var tags: MediaTags {
        builder.build()
    }

    // MARK: - meta

    /// A `meta` box: ISO's, with a version and flags before its children, or QuickTime's, without, told
    /// apart by where its `hdlr` is. Its items are iTunes' or QuickTime's keyed ones by whether a `keys`
    /// box comes with them.
    private mutating func readMeta(_ meta: MP4Box, reader: inout MP4BoxReader) throws {
        let head = try reader.prefix(of: meta, count: 12)
        let skip: UInt64 = MP4Bytes.fourCC(head, at: 4) == "hdlr" ? 0 : 4
        guard meta.body.count > skip else { return }
        let children = try reader.boxes(in: meta.body.lowerBound + skip..<meta.body.upperBound)
        guard let list = children.first(where: { $0.type == "ilst" }) else { return }
        let keys = try children.first { $0.type == "keys" }.flatMap { try reader.body($0) }.map(
            Self.keys
        )
        for item in try reader.boxes(in: list.body) {
            if let keys {
                let index = item.type.unicodeScalars.reduce(0) { $0 << 8 | Int($1.value & 0xFF) }
                guard keys.indices.contains(index - 1) else { continue }
                try readKeyed(item, key: keys[index - 1], reader: &reader)
            } else {
                try readItem(item, reader: &reader)
            }
        }
    }

    /// A `keys` box's names: its version and flags, a count, then each key's size, namespace and name.
    static func keys(_ body: Data) -> [String] {
        var keys: [String] = []
        var cursor = 8
        let count = Int(MP4Bytes.uint32(body, at: 4))
        while keys.count < count, cursor + 8 <= body.count {
            let size = Int(MP4Bytes.uint32(body, at: cursor))
            guard size >= 8, cursor + size <= body.count else { break }
            let start = body.startIndex + cursor + 8
            keys.append(
                String(bytes: body[start..<body.startIndex + cursor + size], encoding: .utf8) ?? ""
            )
            cursor += size
        }
        return keys
    }

    // MARK: - Items

    /// One of iTunes' items, by its box's name.
    mutating func readItem(_ item: MP4Box, reader: inout MP4BoxReader) throws {
        if item.type == "----" {
            try readFreeform(item, reader: &reader)
            return
        }
        let values = try dataBoxes(in: item, reader: &reader)
        switch item.type {
        case "covr":
            builder.pictures += values.compactMap(\.picture)
        case "trkn", "disk":
            for value in values {
                guard let (number, count) = value.pair else { continue }
                let text = count > 0 ? "\(number)/\(count)" : "\(number)"
                builder.add(text, name: item.type, field: item.type == "trkn" ? .track : .disc)
            }
        case "gnre":
            // ID3v1's genre number, plus one.
            for value in values {
                guard let number = value.integer else { continue }
                builder.add(
                    ID3Genre.name(number - 1) ?? "\(number)",
                    name: item.type,
                    field: .genre,
                    rank: 1
                )
            }
        case "©too":
            encoder = values.compactMap(\.text).first
        case "©enc":
            encodedBy = values.compactMap(\.text).first
        default:
            for value in values {
                guard let text = value.text ?? value.integer.map(String.init) else { continue }
                builder.add(
                    text,
                    name: Self.names[item.type] ?? item.type,
                    field: Self.fields[item.type]
                )
            }
        }
    }

    /// A freeform item: `mean`, its namespace ("com.apple.iTunes"), `name`, then its `data`. Listed by
    /// its name alone.
    private mutating func readFreeform(_ item: MP4Box, reader: inout MP4BoxReader) throws {
        let children = try reader.boxes(in: item.body)
        guard let nameBox = children.first(where: { $0.type == "name" }),
              let nameBody = try reader.body(nameBox), nameBody.count > 4
        else { return }
        let name = String(bytes: nameBody.dropFirst(4), encoding: .utf8) ?? ""
        for value in try dataBoxes(in: item, reader: &reader) {
            guard let text = value.text ?? value.integer.map(String.init) else { continue }
            builder.add(text, name: name, field: nil)
        }
    }

    /// One of QuickTime's keyed items.
    private mutating func readKeyed(_ item: MP4Box, key: String, reader: inout MP4BoxReader) throws {
        for value in try dataBoxes(in: item, reader: &reader) {
            if let picture = value.picture, key == "com.apple.quicktime.artwork" {
                builder.pictures.append(picture)
                continue
            }
            guard let text = value.text ?? value.integer.map(String.init) else { continue }
            builder.add(text, name: key, field: Self.keyedFields[key])
        }
    }

    /// One of QuickTime's old text atoms: strings, each a 16-bit length, a 16-bit language and its
    /// bytes. A language below 0x400 is a Macintosh one, whose text is Mac OS Roman; any other is
    /// ISO 639 packed in 15 bits, with UTF-8.
    private mutating func readOldText(_ atom: MP4Box, reader: inout MP4BoxReader) throws {
        guard atom.body.count <= Self.textLimit, let body = try reader.body(atom) else { return }
        if body.count >= 8, MP4Bytes.fourCC(body, at: 4) == "data" {
            try readItem(atom, reader: &reader)
            return
        }
        var cursor = 0
        while cursor + 4 <= body.count {
            let length = Int(MP4Bytes.uint16(body, at: cursor))
            let language = MP4Bytes.uint16(body, at: cursor + 2)
            guard cursor + 4 + length <= body.count else { break }
            let start = body.startIndex + cursor + 4
            let bytes = body[start..<start + length]
            let text = language < 0x400
                ? String(bytes: bytes, encoding: .macOSRoman) ?? ""
                : String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
            if atom.type == "©too" || atom.type == "©swr" {
                encoder = encoder ?? text
            } else {
                builder.add(
                    text,
                    name: Self.names[atom.type] ?? atom.type,
                    field: Self.fields[atom.type]
                )
            }
            cursor += 4 + length
        }
    }

    // MARK: - data

    /// What one `data` box holds.
    private struct Value {
        var text: String?
        var integer: Int?
        /// A track or disc number and its count.
        var pair: (Int, Int)?
        var picture: MediaPicture?
    }

    /// The `data` boxes in `item`: a type (1 UTF-8, 2 UTF-16, 13 JPEG, 14 PNG, 27 BMP, 21 and 22 a
    /// signed and an unsigned integer, 0 bytes whose meaning the item's name gives), a locale, then the
    /// value. A picture is located, not read.
    private func dataBoxes(in item: MP4Box, reader: inout MP4BoxReader) throws -> [Value] {
        var values: [Value] = []
        for box in try reader.boxes(in: item.body) where box.type == "data" && box.body.count >= 8 {
            let head = try reader.prefix(of: box, count: 8)
            let type = MP4Bytes.uint32(head, at: 0) & 0x00FF_FFFF
            let valueRange = box.body.lowerBound + 8..<box.body.upperBound
            var value = Value()
            if let mime = Self.pictureTypes[type] {
                value.picture = MediaPicture(type: nil, mimeType: mime, location: valueRange)
            } else if valueRange.count <= Self.textLimit {
                let bytes = try reader.body(box)?.dropFirst(8) ?? Data()
                switch type {
                case 1: value.text = String(bytes: bytes, encoding: .utf8)
                case 2: value.text = String(bytes: bytes, encoding: .utf16BigEndian)
                case 21, 22: value.integer = Self.integer(bytes, signed: type == 21)
                case 0 where [6, 8].contains(bytes.count):
                    // `trkn` and `disk`: two reserved bytes, the number, the count.
                    value.pair = (
                        Int(MP4Bytes.uint16(bytes, at: 2)),
                        Int(MP4Bytes.uint16(bytes, at: 4))
                    )
                case 0 where bytes.count == 2 || bytes.count == 1:
                    value.integer = Self.integer(bytes, signed: false)
                default: break
                }
            }
            values.append(value)
        }
        return values
    }

    private static let pictureTypes: [UInt32: String] = [
        13: "image/jpeg",
        14: "image/png",
        27: "image/bmp"
    ]

    /// A big-endian integer of one to eight bytes.
    private static func integer(_ bytes: Data, signed: Bool) -> Int? {
        guard (1...8).contains(bytes.count) else { return nil }
        let raw = bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        guard signed, bytes.count < 8 else { return Int(truncatingIfNeeded: raw) }
        let shift = UInt64(64 - 8 * bytes.count)
        return Int(Int64(bitPattern: raw << shift) >> shift)
    }
}
