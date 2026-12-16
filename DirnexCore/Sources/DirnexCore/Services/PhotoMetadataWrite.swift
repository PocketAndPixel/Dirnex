import Foundation

/// Why an edit of a photo's metadata cannot be written (PLAN.md §M46 ▸ Slice 5). Nothing was written.
public enum PhotoEditRefusal: Error, Equatable, Sendable {
    /// The file is not a JPEG or a HEIC, or its head does not read.
    case unsupportedFormat
    /// The EXIF block does not read, and the edit has to change it.
    case damagedEXIF
    /// The XMP packet does not read, and the edit has to change it.
    case damagedXMP
    /// The IPTC records do not read, and the edit has to change them.
    case damagedIPTC
    /// The EXIF block, the XMP packet or the IPTC records would pass the 64 KiB a JPEG segment holds.
    case tooLarge
    /// The HEIF keeps its metadata in a way the writer does not: in a picture sequence, inside `meta`,
    /// or in another file.
    case unsupportedLayout
}

/// A photo's bytes with an edit of its metadata in them (PLAN.md §M46 ▸ Slice 5), and the check that
/// what was written holds nothing else changed. Pure: the save reads and writes the file around it.
enum PhotoMetadataWrite {
    enum Format: Equatable {
        case jpeg
        case heif
    }

    struct Rewritten {
        let format: Format
        let bytes: [UInt8]
        /// The metadata the new bytes should hold.
        let copies: PhotoMetadataCopies
    }

    /// Which writer the file takes, from its first bytes: a JPEG's SOI, or a HEIF whose brands name
    /// HEVC pictures. AVIF and the other HEIF brands are not written until probed.
    static func format(of head: some Collection<UInt8>) -> Format? {
        let bytes = Array(head.prefix(64))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        guard bytes.count >= 16, bytes[4..<8].elementsEqual("ftyp".utf8) else { return nil }
        let size = min(Int(HEIFMetadataFile.uint(bytes, 0, 4)), bytes.count)
        let brands = stride(from: 8, to: size - 3, by: 4).map {
            HEIFMetadataFile.fourCC(bytes[$0..<($0 + 4)])
        }.enumerated().filter { $0.offset != 1 }.map(\.element)
        let heic: Set = ["heic", "heix", "heim", "heis"]
        return brands.contains(where: heic.contains) ? .heif : nil
    }

    /// The file with `edited` written into it, or `nil` when the edit changes nothing the file holds.
    /// `original` is ImageIO's reading of it, which says what the edit changes.
    static func rewrite(
        _ bytes: [UInt8],
        edited: PhotoMetadata,
        original: PhotoDetails
    ) throws(PhotoEditRefusal) -> Rewritten? {
        switch format(of: bytes) {
        case .jpeg:
            guard let file = try? JPEGMetadataFile(bytes) else { throw .unsupportedFormat }
            let copies = try applied(edited, original: original, to: file.copies)
            guard copies != file.copies else { return nil }
            do {
                return try Rewritten(
                    format: .jpeg,
                    bytes: JPEGMetadataWrite.rewrite(file, with: copies),
                    copies: copies
                )
            } catch {
                throw .tooLarge
            }
        case .heif:
            guard let file = try? HEIFMetadataFile(bytes) else { throw .unsupportedFormat }
            let copies = try applied(edited, original: original, to: file.copies)
            guard copies != file.copies else { return nil }
            do {
                return try Rewritten(
                    format: .heif,
                    bytes: HEIFMetadataWrite.rewrite(file, with: copies),
                    copies: copies
                )
            } catch {
                throw .unsupportedLayout
            }
        case nil:
            throw .unsupportedFormat
        }
    }

    private static func applied(
        _ edited: PhotoMetadata,
        original: PhotoDetails,
        to copies: PhotoMetadataCopies
    ) throws(PhotoEditRefusal) -> PhotoMetadataCopies {
        do {
            return try PhotoMetadataEdit.apply(edited, original: original, to: copies)
        } catch {
            switch error {
            case .damagedEXIF: throw .damagedEXIF
            case .damagedXMP: throw .damagedXMP
            case .damagedIPTC: throw .damagedIPTC
            }
        }
    }

    // MARK: - Reading back

    /// Whether `written` holds `rewritten`'s metadata and everything else of `original` as it was.
    static func holdsOnlyTheEdit(_ written: [UInt8], original: [UInt8], rewritten: Rewritten) -> Bool {
        switch rewritten.format {
        case .jpeg:
            guard let file = try? JPEGMetadataFile(written), let old = try? JPEGMetadataFile(
                original
            ) else {
                return false
            }
            return JPEGMetadataWrite.readsAsWritten(file, original: old, copies: rewritten.copies)
        case .heif:
            guard let file = try? HEIFMetadataFile(written), let old = try? HEIFMetadataFile(
                original
            ) else {
                return false
            }
            return heifHoldsOnlyTheEdit(file, original: old, copies: rewritten.copies)
        }
    }

    /// Every box but `meta` and the last `mdat` byte for byte, every `meta` child but the three rebuilt
    /// ones the same, every old item, reference and picture's bytes where its location says, and the
    /// metadata items holding what was asked.
    private static func heifHoldsOnlyTheEdit(
        _ file: HEIFMetadataFile,
        original: HEIFMetadataFile,
        copies: PhotoMetadataCopies
    ) -> Bool {
        let rebuilt: Set = ["iinf", "iloc", "iref"]
        func kept(_ heif: HEIFMetadataFile) -> [ArraySlice<UInt8>] {
            heif.metaChildren.filter { !rebuilt.contains($0.type) }.map { heif.bytes[$0.range] }
        }
        func boxes(_ heif: HEIFMetadataFile) -> [ArraySlice<UInt8>] {
            heif.boxes.dropLast().filter { $0 != heif.meta && $0.type != "mdat" }.map { heif.bytes[
                $0.range
            ] }
        }
        guard file.copies == copies, file.primary == original.primary, kept(file) == kept(original),
              boxes(file) == boxes(original),
              file.items.prefix(original.items.count).map(\.id) == original.items.map(\.id),
              Set(original.references.map(Pair.init)).isSubset(
                  of: Set(file.references.map(Pair.init))
              )
        else { return false }
        let replaced = Set([original.exifItem?.id, original.xmpItem?.id].compactMap(\.self))
        return original.items.allSatisfy { item in
            replaced.contains(item.id) || file.data(of: item.id) == original.data(of: item.id)
        }
    }

    /// A reference made comparable.
    private struct Pair: Hashable {
        let type: String
        let from: UInt32
        let to: [UInt32]

        init(_ reference: HEIFMetadataFile.Reference) {
            type = reference.type
            from = reference.from
            to = reference.to
        }
    }

    /// Whether ImageIO's reading of the written file says what was asked and, for everything else, what
    /// it said before.
    static func readsAsEdited(_ details: PhotoDetails, edited: PhotoMetadata, original: PhotoDetails) -> Bool {
        PhotoMetadata(details).reads(as: edited) && masked(details) == masked(original)
    }

    /// The details with what an edit changes taken out.
    private static func masked(_ details: PhotoDetails) -> PhotoDetails {
        var details = details
        details.dateTaken = nil
        details.location = nil
        details.title = nil
        details.caption = nil
        details.keywords = []
        details.rating = nil
        details.creators = []
        details.copyright = nil
        return details
    }
}
