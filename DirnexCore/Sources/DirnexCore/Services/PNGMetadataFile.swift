import Foundation

/// A PNG file's chunks, read for an edit of its metadata (PLAN.md §M46 ▸ Slice 11): the EXIF block, the
/// XMP packet and the texts, with every other chunk kept as it is.
///
/// ImageIO reads nothing that comes after the picture's data, and of two copies of a kind only one
/// (probed 2026-12-19), so a file with either is refused (``hasUnsupportedLayout``): an edit could not be
/// read back from it, or would leave the other copy saying the old thing.
struct PNGMetadataFile {
    struct Chunk: Equatable, Sendable {
        let type: String
        /// The whole chunk, its length, type and checksum included.
        let range: Range<Int>

        var dataRange: Range<Int> {
            (range.lowerBound + 8)..<(range.upperBound - 4)
        }
    }

    enum Failure: Error, Equatable {
        /// No PNG signature with `IHDR` after it: an app's own PNG, which Xcode writes with a `CgBI` chunk
        /// first, is not one.
        case notPNG
        /// A chunk runs past the file, or none of the picture's data comes before `IEND`.
        case damaged
    }

    /// How a chunk holds the EXIF block or the XMP packet.
    enum Form: Equatable, Sendable {
        /// `eXIf`, or XMP's own `iTXt`.
        case chunk
        /// ImageMagick's text of hexadecimal digits, with what it puts before the block: "Exif\0\0" or
        /// nothing.
        case profile(prefix: [UInt8])
    }

    /// Where the file holds the EXIF block or the XMP packet, and what it holds.
    struct Copy: Equatable, Sendable {
        let index: Int
        let form: Form
        let bytes: [UInt8]
    }

    static let signature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    static let xmpKeyword = "XML:com.adobe.xmp"
    static let exifPrefix = Array("Exif\0\0".utf8)
    /// More than any text here inflates to, so that a small chunk cannot ask for gigabytes.
    static let textLimit = 64 << 20

    let bytes: [UInt8]
    /// Every chunk up to `IEND`.
    let chunks: [Chunk]
    /// The texts among them, by the chunk's index.
    let texts: [Int: PNGText]
    private let exifCopies: [Copy]
    private let xmpCopies: [Copy]

    init(_ bytes: [UInt8]) throws(Failure) {
        guard bytes.starts(with: Self.signature) else { throw .notPNG }
        var chunks: [Chunk] = []
        var offset = Self.signature.count
        while chunks.last?.type != "IEND" {
            guard offset + 12 <= bytes.count else { throw .damaged }
            let size = Int(EXIFBlock.uint32(bytes, at: offset, .bigEndian))
            guard size <= bytes.count - offset - 12 else { throw .damaged }
            let type = String(bytes: bytes[(offset + 4)..<(offset + 8)], encoding: .isoLatin1) ?? ""
            chunks.append(Chunk(type: type, range: offset..<(offset + 12 + size)))
            offset += 12 + size
        }
        guard chunks.first?.type == "IHDR" else { throw .notPNG }
        guard chunks.contains(where: { $0.type == "IDAT" }) else { throw .damaged }
        self.bytes = bytes
        self.chunks = chunks
        var texts: [Int: PNGText] = [:]
        var exif: [Copy] = []
        var xmp: [Copy] = []
        for (index, chunk) in chunks.enumerated() {
            if chunk.type == "eXIf" {
                exif.append(Copy(index: index, form: .chunk, bytes: Array(bytes[chunk.dataRange])))
                continue
            }
            guard let text = PNGText(type: chunk.type, data: bytes[chunk.dataRange]) else { continue }
            texts[index] = text
            if text.keyword == Self.xmpKeyword {
                xmp.append(Copy(index: index, form: .chunk, bytes: text.value))
            } else if let name = text.profileName, let data = text.profile {
                let prefix = name == "exif" && data.starts(with: Self.exifPrefix) ? Self.exifPrefix : [
                ]
                let copy = Copy(
                    index: index, form: .profile(prefix: prefix),
                    bytes: Array(data.dropFirst(prefix.count))
                )
                if name == "exif" { exif.append(copy) }
                if name == "xmp" { xmp.append(copy) }
            }
        }
        self.texts = texts
        exifCopies = exif
        xmpCopies = xmp
    }

    var exif: Copy? {
        exifCopies.first
    }

    var xmp: Copy? {
        xmpCopies.first
    }

    var copies: PhotoMetadataCopies {
        PhotoMetadataCopies(exif: exif?.bytes, xmp: xmp.map { Data($0.bytes) })
    }

    /// Where a new chunk goes: before the picture's data, an animation's first frame, and Apple's `iDOT`,
    /// which every file here has right before the data it counts to (probed 2026-12-19 on 5 596 files).
    var insertionIndex: Int {
        chunks.firstIndex { ["IDAT", "iDOT", "fcTL"].contains($0.type) } ?? chunks.count
    }

    /// Whether an edit could not be read back, or would leave a copy saying the old thing: EXIF or XMP
    /// held twice, or after the picture's data, or in a text ImageIO does not read, or the IPTC and
    /// Photoshop records ImageMagick keeps, which ImageIO does not read either.
    var hasUnsupportedLayout: Bool {
        let held = exifCopies + xmpCopies
        let unread = texts.values.contains { text in
            (text.keyword == Self.xmpKeyword && text.kind != .international)
                || text.profileName.map { !["exif", "xmp", "icc", "icm"].contains($0) } ?? false
                || (text.profileName != nil && text.profile == nil)
        }
        return exifCopies.count > 1 || xmpCopies.count > 1 || unread
            || held.contains { $0.index >= insertionIndex }
    }

    /// The bytes after `IEND`, which some programs write and every reader passes over.
    var trailing: ArraySlice<UInt8> {
        bytes[(chunks.last?.range.upperBound ?? bytes.count)...]
    }

    /// A chunk's bytes: its length, type, data and checksum.
    static func chunk(_ type: String, _ data: [UInt8]) -> [UInt8] {
        let body = Array(type.utf8) + data
        return EXIFBlock.bytes(of: UInt32(data.count), .bigEndian) + body
            + EXIFBlock.bytes(of: CRC32.checksum(of: Data(body)), .bigEndian)
    }
}

/// One of a PNG's texts: a keyword and what it says, in any of the three chunks PNG has for them.
struct PNGText: Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case plain = "tEXt"
        case compressed = "zTXt"
        case international = "iTXt"
    }

    let kind: Kind
    let keyword: String
    /// The text's bytes, inflated where the chunk is compressed.
    let value: [UInt8]

    /// `nil` for a chunk that is not a text, or does not read.
    init?(type: String, data: ArraySlice<UInt8>) {
        guard let kind = Kind(rawValue: type), let end = data.firstIndex(of: 0) else { return nil }
        self.kind = kind
        keyword = String(bytes: data[..<end], encoding: .isoLatin1) ?? ""
        let rest = data[(end + 1)...]
        func inflated(_ data: ArraySlice<UInt8>) -> [UInt8]? {
            ZlibInflate.inflated(Data(data), limit: PNGMetadataFile.textLimit).map { [UInt8]($0) }
        }
        switch kind {
        case .plain:
            value = Array(rest)
        case .compressed:
            guard rest.first == 0, let text = inflated(rest.dropFirst()) else { return nil }
            value = text
        case .international:
            // Whether it is compressed, how, the language, and the keyword in it.
            guard rest.count >= 4, let language = rest.dropFirst(2).firstIndex(of: 0),
                  let translated = rest[(language + 1)...].firstIndex(of: 0)
            else { return nil }
            let text = rest[(translated + 1)...]
            guard rest.first == 1 else {
                value = Array(text)
                return
            }
            guard let text = inflated(text) else { return nil }
            value = text
        }
    }

    /// The chunk saying `text` under `keyword`: `tEXt` where it is ASCII, which every reader reads, else
    /// `iTXt`, which says it is UTF-8.
    static func chunk(_ keyword: String, _ text: String) -> [UInt8] {
        text.allSatisfy(\.isASCII)
            ? PNGMetadataFile.chunk(Kind.plain.rawValue, Array("\(keyword)\0\(text)".utf8))
            : international(keyword, Array(text.utf8))
    }

    static func international(_ keyword: String, _ text: [UInt8]) -> [UInt8] {
        PNGMetadataFile.chunk(Kind.international.rawValue, Array("\(keyword)\0\0\0\0\0".utf8) + text)
    }

    // MARK: - ImageMagick's profiles

    private static let profileKeyword = "Raw profile type "

    /// "exif", "iptc", "8bim", "xmp" or "APP1" for a text ImageMagick keeps a block of bytes in.
    var profileName: String? {
        keyword.hasPrefix(Self.profileKeyword) ? String(keyword.dropFirst(Self.profileKeyword.count)) : nil
    }

    /// The block: after a line with its name and one with its length, as hexadecimal digits with a
    /// newline every 72. `nil` where it does not read.
    var profile: [UInt8]? {
        let fields = value.split(whereSeparator: { $0 == 0x0A || $0 == 0x20 || $0 == 0x0D })
        guard fields.count >= 2, let count = Int(String(bytes: fields[1], encoding: .ascii) ?? ""),
              count <= PNGMetadataFile.textLimit
        else { return nil }
        var digits: [UInt8] = []
        for byte in fields.dropFirst(2).joined() {
            guard let digit = Character(UnicodeScalar(byte)).hexDigitValue else { return nil }
            digits.append(UInt8(digit))
        }
        guard digits.count == 2 * count else { return nil }
        return (0..<count).map { digits[2 * $0] << 4 | digits[2 * $0 + 1] }
    }

    /// The chunk holding `bytes` as ImageMagick's profile `name`, not compressed.
    static func profile(_ name: String, _ bytes: [UInt8]) -> [UInt8] {
        let digits = Array("0123456789abcdef".utf8)
        let hex = bytes.flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 0xF)]] }
        let size = String(bytes.count)
        var text = Array("\(profileKeyword)\(name)\0\n\(name)\n".utf8)
        text += Array((String(repeating: " ", count: max(0, 8 - size.count)) + size).utf8) + [0x0A]
        for start in stride(from: 0, to: hex.count, by: 72) {
            text += hex[start..<min(hex.count, start + 72)] + [0x0A]
        }
        return PNGMetadataFile.chunk(Kind.plain.rawValue, text)
    }
}
