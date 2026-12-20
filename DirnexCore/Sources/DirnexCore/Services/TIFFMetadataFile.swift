import Foundation

/// A TIFF's directories, found by following the header to the first page, each page to the next, and each
/// page to the smaller pictures and the sensor data a RAW file hangs under it (PLAN.md §M46 ▸ Slice 11).
///
/// Read through a closure, so that one walk serves a file on disk, of which only the directories are
/// read, and the bytes of one already read whole.
struct TIFFDirectories {
    /// `count` bytes at an offset, or fewer where the file ends.
    typealias Read = (_ offset: Int, _ count: Int) -> [UInt8]

    struct Table: Equatable, Sendable {
        /// Which page it is, or hangs under.
        let page: Int
        /// Whether it hangs under the page (`SubIFDs`) rather than being the page's own.
        let isSubdirectory: Bool
        let offset: Int
        let entries: [EXIFBlock.Entry]

        func entry(_ tag: UInt16) -> EXIFBlock.Entry? {
            entries.first { $0.tag == tag }
        }
    }

    enum Failure: Error, Equatable {
        /// No "II" or "MM" with 42 after it, a BigTIFF's 43 among them.
        case notTIFF
        /// A directory that does not read, or is reached twice, or more of them than ``limit``.
        case damaged
    }

    enum Tag {
        static let photometric: UInt16 = 0x0106
        static let subdirectories: UInt16 = 0x014A
        static let filterPattern: UInt16 = 0x828E
        static let dngVersion: UInt16 = 0xC612
    }

    /// The most directories a file may have: the files here have 7 pages at most (probed 2026-12-19).
    static let limit = 2000

    let order: EXIFBlock.ByteOrder
    /// Each page's table, followed by the ones under it.
    let tables: [Table]
    /// Canon's mark after the header, which a CR2 carries.
    private let isCanonRAW: Bool

    init(_ read: Read) throws(Failure) {
        let header = read(0, 16)
        guard let order = EXIFBlock.byteOrder(header) else { throw .notTIFF }
        self.order = order
        isCanonRAW = header.count >= 10 && header[8..<10].elementsEqual("CR".utf8)
        var tables: [Table] = []
        var seen: Set<Int> = []
        var next = Int(EXIFBlock.uint32(header, at: 4, order))
        var page = 0
        repeat {
            let table = try Self.table(
                read,
                at: next,
                page: page,
                isSubdirectory: false,
                order,
                &seen
            )
            tables.append(table.table)
            try Self.appendSubdirectories(of: table.table, read, order, &seen, &tables)
            next = table.next
            page += 1
        } while next != 0
        self.tables = tables
    }

    /// Whether the file is a camera's RAW, which is a TIFF in shape and stays read-only: a directory holds
    /// what the sensor saw, not a picture, or names DNG's version. The 1 264 NEFs and 10 DNGs here each
    /// do, and none of the 10 724 TIFFs does (probed 2026-12-19). Its own name is no proof, since Canon's
    /// first EOS-1D called its RAW files `.TIF`.
    var isRAW: Bool {
        isCanonRAW || tables.contains { table in
            let photometric = table.entry(Tag.photometric).map { entry in
                EXIFBlock.unitSize(entry.type) == 4
                    ? Int(EXIFBlock.uint32(entry.field, at: 0, order))
                    : Int(EXIFBlock.uint16(entry.field, at: 0, order))
            }
            return photometric == 32803 || photometric == 34892
                || table.entry(Tag.dngVersion) != nil || table.entry(Tag.filterPattern) != nil
        }
    }

    private static func appendSubdirectories(
        of table: Table,
        _ read: Read,
        _ order: EXIFBlock.ByteOrder,
        _ seen: inout Set<Int>,
        _ tables: inout [Table]
    ) throws(Failure) {
        guard let entry = table.entry(Tag.subdirectories), EXIFBlock.unitSize(entry.type) == 4 else { return }
        let count = Int(entry.count)
        guard count <= limit else { throw .damaged }
        let start = Int(EXIFBlock.uint32(entry.field, at: 0, order))
        let offsets = count <= 1 ? entry.field : read(start, 4 * count)
        guard offsets.count >= 4 * count else { throw .damaged }
        for index in 0..<count {
            let offset = Int(EXIFBlock.uint32(offsets, at: 4 * index, order))
            let under = try Self.table(
                read, at: offset, page: table.page, isSubdirectory: true, order, &seen
            )
            tables.append(under.table)
            try appendSubdirectories(of: under.table, read, order, &seen, &tables)
        }
    }

    private static func table( // swiftlint:disable:this function_parameter_count
        _ read: Read,
        at offset: Int,
        page: Int,
        isSubdirectory: Bool,
        _ order: EXIFBlock.ByteOrder,
        _ seen: inout Set<Int>
    ) throws(Failure) -> (table: Table, next: Int) {
        guard offset >= 8, seen.count < limit, seen.insert(offset).inserted else { throw .damaged }
        let head = read(offset, 2)
        guard head.count == 2 else { throw .damaged }
        let count = Int(EXIFBlock.uint16(head, at: 0, order))
        let body = read(offset + 2, 12 * count + 4)
        guard count <= EXIFBlock.entryLimit, body.count >= 12 * count else { throw .damaged }
        let entries = (0..<count).map { EXIFBlock.entry(body, at: 12 * $0, order) }
        let next = body.count >= 12 * count + 4 ? Int(EXIFBlock.uint32(body, at: 12 * count, order)) : 0
        let table = Table(
            page: page,
            isSubdirectory: isSubdirectory,
            offset: offset,
            entries: entries
        )
        return (table, next)
    }
}

/// A TIFF file read for an edit of its pages' metadata (PLAN.md §M46 ▸ Slice 11). Its structure is the one
/// EXIF borrows, so ``EXIFBlock`` reads a page and ``EXIFBlockEditor`` edits it where it lies; XMP, IPTC and
/// Photoshop's resources are entries of the page's own directory.
struct TIFFMetadataFile {
    enum Tag {
        static let xmp: UInt16 = 0x02BC
        static let iptc: UInt16 = 0x83BB
        static let photoshop: UInt16 = 0x8649
    }

    enum Failure: Error, Equatable {
        case notTIFF
        case damaged
        /// A camera's RAW.
        case raw
    }

    let bytes: [UInt8]
    let directories: TIFFDirectories

    var order: EXIFBlock.ByteOrder {
        directories.order
    }

    init(_ bytes: [UInt8]) throws(Failure) {
        do {
            directories = try TIFFDirectories { offset, count in
                guard offset < bytes.count else { return [] }
                return Array(bytes[offset..<min(bytes.count, offset + count)])
            }
        } catch {
            throw error == .notTIFF ? .notTIFF : .damaged
        }
        guard !directories.isRAW else { throw .raw }
        self.bytes = bytes
    }

    /// Where each page's directory is, in the pages' order.
    var pages: [Int] {
        directories.tables.filter { !$0.isSubdirectory }.map(\.offset)
    }

    // MARK: - What lies where

    /// Entries naming where a picture's data is, with the ones saying how long each piece is.
    private static let dataTags: [(offsets: UInt16, counts: UInt16)] = [
        (0x0111, 0x0117), // Strips.
        (0x0144, 0x0145), // Tiles.
        (0x0201, 0x0202) // A JPEG thumbnail.
    ]

    /// The bytes of every picture: strips, tiles and thumbnails, on the pages and under them.
    var pictureRanges: [Range<Int>] {
        directories.tables.flatMap { table in
            Self.dataTags.flatMap { tags -> [Range<Int>] in
                let offsets = numbers(table.entry(tags.offsets))
                let counts = numbers(table.entry(tags.counts))
                return zip(offsets, counts).map { offset, count in
                    let start = min(offset, bytes.count)
                    return start..<(start + min(count, bytes.count - start))
                }
            }
        }
    }

    /// The tables and values of every directory: the pages', those under them, and each page's EXIF, place
    /// and interoperability.
    func metadataRanges() throws(EXIFBlock.Failure) -> [Range<Int>] {
        var ranges: [Range<Int>] = []
        for table in directories.tables {
            if table.isSubdirectory {
                let directory = EXIFBlock.Directory(
                    offset: table.offset,
                    entries: table.entries,
                    next: 0
                )
                ranges.append(directory.tableRange)
                ranges += table.entries.compactMap(valueRange)
            } else {
                let block = try EXIFBlock(page: table.offset, of: bytes)
                for directory in block.directories.values {
                    ranges.append(directory.tableRange)
                    ranges += directory.entries.compactMap(block.valueRange(of:))
                }
            }
        }
        return ranges
    }

    /// The bytes two things in the file both use, which clearing one of them would take from the other. No
    /// file here has any (probed 2026-12-19), but a writer may let two pages share a value.
    func sharedRanges() throws(EXIFBlock.Failure) -> [Range<Int>] {
        let used = try metadataRanges() + pictureRanges
        var shared: [Range<Int>] = []
        var reach = 0
        for range in used.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            // Whatever earlier range reaches furthest covers every overlap this one has.
            if range.lowerBound < reach {
                shared.append(range.lowerBound..<min(reach, range.upperBound))
            }
            reach = max(reach, range.upperBound)
        }
        return shared
    }

    private func valueRange(_ entry: EXIFBlock.Entry) -> Range<Int>? {
        EXIFBlock.valueRange(of: entry, in: bytes, order)
    }

    /// A SHORT or LONG entry's numbers.
    private func numbers(_ entry: EXIFBlock.Entry?) -> [Int] {
        guard let entry, let unit = EXIFBlock.unitSize(entry.type), unit == 2 || unit == 4 else { return [
        ] }
        let size = unit * Int(entry.count)
        let value: [UInt8]
        if size <= 4 {
            value = Array(entry.field.prefix(size))
        } else if let range = valueRange(entry) {
            value = Array(bytes[range])
        } else {
            return []
        }
        return stride(from: 0, to: value.count - unit + 1, by: unit).map { at in
            unit == 2 ? Int(EXIFBlock.uint16(value, at: at, order)) : Int(
                EXIFBlock.uint32(value, at: at, order)
            )
        }
    }
}
