import Foundation

/// A HEIF's items and where their bytes lie, read for an edit of its metadata (PLAN.md §M46 ▸ Slice 5).
///
/// A HEIC keeps each picture tile, its grid, a gain map, the EXIF block and an XMP packet as items:
/// `iinf` names them, `iloc` says where their bytes are, mostly as offsets into the file, and `iref`'s
/// `cdsc` links a metadata item to the picture it describes. ImageIO's own rewrite left the EXIF item
/// as it was, so a date or a place written through it never read back (probed 2026-12-16).
struct HEIFMetadataFile: Sendable {
    struct Box: Equatable, Sendable {
        let type: String
        /// The whole box, its header included.
        let range: Range<Int>
        let headerSize: Int
        var body: Range<Int> {
            (range.lowerBound + headerSize)..<range.upperBound
        }
    }

    struct Item: Equatable, Sendable {
        let id: UInt32
        let type: String
        let contentType: String?
        /// The `infe` box as stored.
        let box: Range<Int>
    }

    struct Extent: Equatable, Sendable {
        let index: UInt64
        let offset: UInt64
        let length: UInt64
    }

    struct Location: Equatable, Sendable {
        let id: UInt32
        let constructionMethod: UInt8
        let dataReferenceIndex: UInt16
        let baseOffset: UInt64
        let extents: [Extent]
    }

    struct LocationLayout: Equatable, Sendable {
        let version: UInt8
        let offsetSize: Int
        let lengthSize: Int
        let baseOffsetSize: Int
        let indexSize: Int
    }

    struct Reference: Equatable, Sendable {
        let type: String
        let from: UInt32
        let to: [UInt32]
    }

    enum Failure: Error, Equatable {
        /// No `ftyp`, `meta`, `pitm`, `iinf` or `iloc`, or one of them does not read.
        case notHEIF
    }

    static let exifType = "Exif"
    static let xmpContentType = "application/rdf+xml"

    let bytes: [UInt8]
    let boxes: [Box]
    let meta: Box
    /// The boxes inside `meta`, after its version and flags.
    let metaChildren: [Box]
    let primary: UInt32
    let iinfVersion: UInt8
    let items: [Item]
    let layout: LocationLayout
    let locations: [Location]
    let irefVersion: UInt8?
    let references: [Reference]

    init(_ bytes: [UInt8]) throws(Failure) {
        self.bytes = bytes
        let boxes = try Self.boxes(bytes, in: 0..<bytes.count)
        guard boxes.first?.type == "ftyp", let meta = boxes.first(where: { $0.type == "meta" }),
              meta.body.count >= 4 else { throw .notHEIF }
        self.boxes = boxes
        self.meta = meta
        let children = try Self.boxes(bytes, in: (meta.body.lowerBound + 4)..<meta.body.upperBound)
        metaChildren = children
        guard let pitm = children.first(where: { $0.type == "pitm" }), pitm.body.count >= 6 else { throw .notHEIF }
        primary = bytes[pitm.body.lowerBound] == 0
            ? UInt32(Self.uint(bytes, pitm.body.lowerBound + 4, 2))
            : UInt32(Self.uint(bytes, pitm.body.lowerBound + 4, 4))
        guard let iinf = children.first(where: { $0.type == "iinf" }) else { throw .notHEIF }
        (iinfVersion, items) = try Self.items(bytes, iinf)
        guard let iloc = children.first(where: { $0.type == "iloc" }) else { throw .notHEIF }
        (layout, locations) = try Self.locations(bytes, iloc)
        if let iref = children.first(where: { $0.type == "iref" }) {
            (irefVersion, references) = try Self.references(bytes, iref)
        } else {
            irefVersion = nil
            references = []
        }
    }

    // MARK: - The metadata items

    /// The item of `type` (and `contentType`) whose `cdsc` reference names the primary picture.
    private func describing(type: String, contentType: String? = nil) -> Item? {
        let describers = Set(
            references.filter { $0.type == "cdsc" && $0.to.contains(primary) }.map(\.from)
        )
        return items.first {
            $0.type == type && describers.contains($0.id) && (
                contentType == nil || $0.contentType == contentType
            )
        }
    }

    var exifItem: Item? {
        describing(type: Self.exifType)
    }

    var xmpItem: Item? {
        describing(type: "mime", contentType: Self.xmpContentType)
    }

    func location(of id: UInt32) -> Location? {
        locations.first { $0.id == id }
    }

    /// Where an item's bytes lie in the file, `nil` for one kept anywhere but in this file's own bytes.
    func fileRanges(of id: UInt32) -> [Range<Int>]? {
        guard let location = location(of: id), location.dataReferenceIndex == 0 else { return nil }
        switch location.constructionMethod {
        case 0:
            return location.extents.map { extent in
                let start = Int(clamping: location.baseOffset + extent.offset)
                let end = extent.length == 0 ? bytes.count : start + Int(clamping: extent.length)
                return min(start, bytes.count)..<min(end, bytes.count)
            }
        case 1:
            guard let idat = metaChildren.first(where: { $0.type == "idat" }) else { return nil }
            return location.extents.map { extent in
                let start = idat.body.lowerBound + Int(clamping: location.baseOffset + extent.offset)
                let end = extent.length == 0 ? idat.body.upperBound : start + Int(
                    clamping: extent.length
                )
                return min(start, idat.body.upperBound)..<min(end, idat.body.upperBound)
            }
        default:
            return nil
        }
    }

    func data(of id: UInt32) -> [UInt8]? {
        fileRanges(of: id).map { $0.flatMap { bytes[$0] } }
    }

    /// How many bytes come before the TIFF block in the EXIF item: its four-byte offset, then as many
    /// as it says, "Exif\0\0" in every file here.
    static func exifPrefixLength(_ data: [UInt8]) -> Int? {
        guard data.count >= 4 else { return nil }
        let skip = Int(uint(data, 0, 4))
        return skip <= data.count - 4 ? 4 + skip : nil
    }

    /// The copies the file holds for its primary picture.
    var copies: PhotoMetadataCopies {
        let exif = exifItem.flatMap { data(of: $0.id) }.flatMap { data in
            Self.exifPrefixLength(data).map { Array(data[$0...]) }
        }
        return PhotoMetadataCopies(
            exif: exif,
            xmp: xmpItem.flatMap { data(of: $0.id) }.map { Data($0) },
            iptc: nil
        )
    }
}
