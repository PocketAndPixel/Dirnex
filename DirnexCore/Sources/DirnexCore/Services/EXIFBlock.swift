/// The TIFF structure EXIF is written in, as a JPEG's APP1 segment and a HEIF's `Exif` item carry it
/// (PLAN.md §M46 ▸ Slice 5): a byte order, then directories of twelve-byte entries, each a tag, a type,
/// a count and either the value itself, where it fits in four bytes, or where in the block it lies.
///
/// Read here so that an edit can leave every byte where it was. A maker note is a blob whose own
/// offsets often count from the start of this block (Canon's and Nokia's do), so moving it breaks it;
/// ImageIO's rewrite dropped all 453 on the development Mac (probed 2026-12-16). So nothing here moves:
/// ``EXIFBlockEditor`` writes what changes after what is there.
struct EXIFBlock: Equatable, Sendable {
    enum ByteOrder: Equatable, Sendable {
        /// "II", which phones mostly write.
        case littleEndian
        /// "MM", which Apple and most cameras write.
        case bigEndian
    }

    /// The directories an edit knows by name.
    enum DirectoryKind: Hashable, Sendable, CaseIterable {
        /// IFD0: the camera, the program, and the pointers to the others.
        case primary
        /// The EXIF directory: the exposure and the dates.
        case exif
        case gps
        /// The interoperability directory under the EXIF one.
        case interoperability
        /// IFD1, the thumbnail's.
        case thumbnail
    }

    struct Entry: Equatable, Sendable {
        let tag: UInt16
        let type: UInt16
        let count: UInt32
        /// The four bytes after the count, as stored: the value, or where it lies.
        let field: [UInt8]
    }

    struct Directory: Equatable, Sendable {
        /// Where its entry count lies in the block.
        let offset: Int
        let entries: [Entry]
        /// The offset of the next directory, 0 for none: IFD0's names the thumbnail's.
        let next: UInt32

        /// The bytes the count, the entries and the next pointer take.
        var tableRange: Range<Int> {
            offset..<(offset + 2 + 12 * entries.count + 4)
        }

        func entry(_ tag: UInt16) -> Entry? {
            entries.first { $0.tag == tag }
        }
    }

    enum Failure: Error, Equatable {
        /// No "II" or "MM" with 42 after it.
        case notTIFF
        /// A directory or its entries run past the block, or one is reached twice.
        case damagedDirectory
    }

    let bytes: [UInt8]
    let order: ByteOrder
    let directories: [DirectoryKind: Directory]

    /// The tags that point at the named directories.
    enum PointerTag {
        static let exif: UInt16 = 0x8769
        static let gps: UInt16 = 0x8825
        static let interoperability: UInt16 = 0xA005
    }

    /// The most entries a directory may hold before it reads as nonsense.
    static let entryLimit = 1000

    init(_ bytes: [UInt8]) throws(Failure) {
        guard let order = Self.byteOrder(bytes) else { throw .notTIFF }
        let primary = Int(Self.uint32(bytes, at: 4, order))
        try self.init(bytes, order: order, primaryAt: primary, hasThumbnail: true)
    }

    /// One page of a TIFF file, whose directory is at `offset`: the file's bytes, with that directory as
    /// the primary one. The directory after it is the next page rather than a thumbnail's, so it is not
    /// read here.
    init(page offset: Int, of bytes: [UInt8]) throws(Failure) {
        guard let order = Self.byteOrder(bytes) else { throw .notTIFF }
        try self.init(bytes, order: order, primaryAt: offset, hasThumbnail: false)
    }

    private init(
        _ bytes: [UInt8],
        order: ByteOrder,
        primaryAt offset: Int,
        hasThumbnail: Bool
    ) throws(Failure) {
        self.bytes = bytes
        self.order = order
        var found: [DirectoryKind: Directory] = [:]
        var seen: Set<Int> = []
        let primary = try Self.directory(bytes, at: offset, order, &seen)
        found[.primary] = primary
        if hasThumbnail, primary.next != 0 {
            // A thumbnail directory that does not read is left out rather than failing the block: it
            // is kept byte for byte either way.
            found[.thumbnail] = try? Self.directory(bytes, at: Int(primary.next), order, &seen)
        }
        if let pointer = primary.entry(PointerTag.exif) {
            let exif = try Self.directory(bytes, at: Int(Self.pointer(pointer, order)), order, &seen)
            found[.exif] = exif
            if let pointer = exif.entry(PointerTag.interoperability) {
                found[.interoperability] = try? Self.directory(
                    bytes, at: Int(Self.pointer(pointer, order)), order, &seen
                )
            }
        }
        if let pointer = primary.entry(PointerTag.gps) {
            found[.gps] = try Self.directory(
                bytes,
                at: Int(Self.pointer(pointer, order)),
                order,
                &seen
            )
        }
        directories = found
    }

    // MARK: - Values

    /// Bytes a value of `type` takes, or `nil` for a type TIFF does not define, whose value is then
    /// left alone wherever it is.
    static func unitSize(_ type: UInt16) -> Int? {
        switch type {
        case 1, 2, 6, 7: 1
        case 3, 8: 2
        case 4, 9, 11, 13: 4
        case 5, 10, 12: 8
        default: nil
        }
    }

    /// Where `entry`'s value lies in the block when it does not fit in the entry, `nil` when it does or
    /// when its type or its place cannot be read.
    func valueRange(of entry: Entry) -> Range<Int>? {
        Self.valueRange(of: entry, in: bytes, order)
    }

    static func valueRange(of entry: Entry, in bytes: [UInt8], _ order: ByteOrder) -> Range<Int>? {
        guard let unit = unitSize(entry.type) else { return nil }
        let size = unit * Int(entry.count)
        guard size > 4 else { return nil }
        let start = Int(uint32(entry.field, at: 0, order))
        guard start <= bytes.count, size <= bytes.count - start else { return nil }
        return start..<(start + size)
    }

    /// `entry`'s value bytes, empty for one that cannot be read.
    func value(of entry: Entry) -> [UInt8] {
        guard let unit = Self.unitSize(entry.type) else { return [] }
        let size = unit * Int(entry.count)
        if size <= 4 { return Array(entry.field.prefix(size)) }
        guard let range = valueRange(of: entry) else { return [] }
        return Array(bytes[range])
    }

    func entry(_ tag: UInt16, in kind: DirectoryKind) -> Entry? {
        directories[kind]?.entry(tag)
    }

    /// An ASCII value as text: up to its first NUL, as UTF-8, which ImageIO writes and reads there
    /// (probed 2026-12-16), else Latin-1. `nil` for an entry that is not there or not text.
    func text(_ tag: UInt16, in kind: DirectoryKind) -> String? {
        guard let entry = entry(tag, in: kind), entry.type == 2 || entry.type == 7 else { return nil }
        let bytes = value(of: entry).prefix { $0 != 0 }
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1)
    }

    /// The rationals of a RATIONAL value, as doubles; empty where any denominator is 0.
    func rationals(_ tag: UInt16, in kind: DirectoryKind) -> [Double] {
        guard let entry = entry(tag, in: kind), entry.type == 5 else { return [] }
        let value = value(of: entry)
        let parts = stride(from: 0, to: value.count - 7, by: 8).map { offset in
            (Self.uint32(value, at: offset, order), Self.uint32(value, at: offset + 4, order))
        }
        guard parts.allSatisfy({ $0.1 != 0 }) else { return [] }
        return parts.map { Double($0.0) / Double($0.1) }
    }

    /// A BYTE, SHORT or LONG value's first number.
    func integer(_ tag: UInt16, in kind: DirectoryKind) -> Int? {
        guard let entry = entry(tag, in: kind) else { return nil }
        let value = value(of: entry)
        switch entry.type {
        case 1, 7: return value.first.map(Int.init)
        case 3 where value.count >= 2: return Int(Self.uint16(value, at: 0, order))
        case 4 where value.count >= 4: return Int(Self.uint32(value, at: 0, order))
        default: return nil
        }
    }

    // MARK: - Reading

    /// The byte order a TIFF header names, `nil` for bytes that are not one: a BigTIFF's version is 43.
    static func byteOrder(_ bytes: [UInt8]) -> ByteOrder? {
        guard bytes.count >= 8 else { return nil }
        let order: ByteOrder
        switch (bytes[0], bytes[1]) {
        case (0x49, 0x49): order = .littleEndian
        case (0x4D, 0x4D): order = .bigEndian
        default: return nil
        }
        return uint16(bytes, at: 2, order) == 42 ? order : nil
    }

    private static func directory(
        _ bytes: [UInt8],
        at offset: Int,
        _ order: ByteOrder,
        _ seen: inout Set<Int>
    ) throws(Failure) -> Directory {
        guard offset >= 8, offset <= bytes.count - 2, seen.insert(offset).inserted else {
            throw .damagedDirectory
        }
        let count = Int(uint16(bytes, at: offset, order))
        let end = offset + 2 + 12 * count
        guard count <= entryLimit, end <= bytes.count else { throw .damagedDirectory }
        let entries = (0..<count).map { entry(bytes, at: offset + 2 + 12 * $0, order) }
        // A last directory written without its next pointer still reads: the pointer is then nothing.
        let next = end + 4 <= bytes.count ? uint32(bytes, at: end, order) : 0
        return Directory(offset: offset, entries: entries, next: next)
    }

    /// The twelve bytes of an entry at `start`.
    static func entry(_ bytes: [UInt8], at start: Int, _ order: ByteOrder) -> Entry {
        Entry(
            tag: uint16(bytes, at: start, order),
            type: uint16(bytes, at: start + 2, order),
            count: uint32(bytes, at: start + 4, order),
            field: Array(bytes[(start + 8)..<(start + 12)])
        )
    }

    static func pointer(_ entry: Entry, _ order: ByteOrder) -> UInt32 {
        uint32(entry.field, at: 0, order)
    }

    static func uint16(_ bytes: [UInt8], at offset: Int, _ order: ByteOrder) -> UInt16 {
        let first = UInt16(bytes[offset])
        let second = UInt16(bytes[offset + 1])
        return order == .bigEndian ? first << 8 | second : second << 8 | first
    }

    static func uint32(_ bytes: [UInt8], at offset: Int, _ order: ByteOrder) -> UInt32 {
        let value = (0..<4).reduce(UInt32(0)) { $0 << 8 | UInt32(bytes[offset + $1]) }
        return order == .bigEndian ? value : value.byteSwapped
    }

    static func bytes(of value: UInt16, _ order: ByteOrder) -> [UInt8] {
        let big = [UInt8(value >> 8), UInt8(value & 0xFF)]
        return order == .bigEndian ? big : big.reversed()
    }

    static func bytes(of value: UInt32, _ order: ByteOrder) -> [UInt8] {
        let big = (0..<4).map { UInt8(value >> (24 - 8 * $0) & 0xFF) }
        return order == .bigEndian ? big : big.reversed()
    }
}
