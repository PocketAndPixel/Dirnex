import Foundation
import Testing

@testable import DirnexCore

/// A JPEG's new metadata written into the file's bytes with every other byte kept (PLAN.md
/// §M46 ▸ Slice 5): ImageIO's own rewrite dropped what it did not know (probed 2026-12-16).
@Suite("Photo file write")
struct PhotoFileWriteTests {
    private typealias Writer = PhotoTestWriter

    static func cameraDetails() -> PhotoDetails {
        var details = PhotoDetails()
        details.orientation = 6
        details.dateTaken = PhotoDate(year: 2020, month: 1, day: 2, hour: 3, minute: 4, second: 5)
        details.caption = "An old caption"
        details.creators = ["Old Artist"]
        details.title = "Old title"
        return details
    }

    static func rewrite(
        _ bytes: [UInt8],
        from original: PhotoDetails = cameraDetails(),
        _ change: (inout PhotoMetadata) -> Void
    ) throws -> PhotoMetadataWrite.Rewritten {
        var edited = PhotoMetadata(original)
        change(&edited)
        return try #require(
            try PhotoMetadataWrite.rewrite(bytes, edited: edited, original: original)
        )
    }

    // MARK: - JPEG

    /// A phone's JPEG: APP0, EXIF, XMP, a vendor APP6, a comment, Photoshop's records, the tables.
    private static func phoneJPEG(digest: [UInt8]? = nil) -> Writer.JPEG {
        let records = Writer.records([(5, "Old title"), (120, "An old caption")])
        return Writer.JPEG(segments: [
            Writer.app0(),
            Writer.exif(Writer.cameraTIFF().bytes()),
            Writer.xmp(Writer.packet("<vendor:Thing>kept</vendor:Thing>")),
            (0xE6, Array("VENDOR\0".utf8) + Array(repeating: 0x42, count: 30)),
            (0xFE, Array("A comment".utf8)),
            Writer.photoshop(records, digest: digest),
            (0xDB, [0] + Array(repeating: 1, count: 64))
        ])
    }

    @Test(
        "JPEG: the copies replaced in their places, every other segment and the scan byte for byte"
    )
    func jpeg() throws {
        let original = Self.phoneJPEG().bytes()
        let rewritten = try Self.rewrite(original) {
            $0.title = "New title"
            $0.dateTaken = PhotoDate(year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9)
        }
        #expect(rewritten.format == .jpeg)
        let old = try JPEGMetadataFile(original)
        let new = try JPEGMetadataFile(rewritten.bytes)
        #expect(
            new.segments.map(\.marker) == old.segments.map(\.marker),
            "nothing added, dropped or moved"
        )
        for (newSegment, oldSegment) in zip(new.segments, old.segments)
            where ![old.exifSegment, old.xmpSegment, old.photoshopSegment].contains(oldSegment) {
            #expect(new.bytes[newSegment.range] == old.bytes[oldSegment.range])
        }
        #expect(new.bytes[new.scanStart...] == old.bytes[old.scanStart...])
        #expect(new.copies == rewritten.copies)
        #expect(JPEGMetadataWrite.readsAsWritten(new, original: old, copies: rewritten.copies))
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: original,
                rewritten: rewritten
            )
        )
        // The vendor's XMP is kept, the resource beside the records too.
        let packet = try XMPPacket(try #require(new.copies.xmp))
        #expect(packet.text(.title) == "New title")
        #expect(new.photoshopResources?.resources.first?.id == 0x03ED)
        #expect(
            try IPTCRecords(try #require(new.copies.iptc)).texts(IPTCRecords.Number.title) == [
                "New title"
            ]
        )
    }

    @Test("JPEG: a digest that matched the records is made again, a stale one is left stale")
    func digest() throws {
        let matching = try Self.rewrite(Self.phoneJPEG().bytes()) { $0.title = "New title" }
        let file = try JPEGMetadataFile(matching.bytes)
        let records = try #require(file.copies.iptc)
        #expect(
            file.photoshopResources?.data(PhotoshopResources.ResourceID.iptcDigest) == IPTCRecords.digest(
                records
            )
        )

        let stale = Array(repeating: UInt8(0xEE), count: 16)
        let staleFile = try JPEGMetadataFile(try Self.rewrite(Self.phoneJPEG(digest: stale).bytes()) {
            $0.title = "New title"
        }.bytes)
        #expect(
            staleFile.photoshopResources?.data(PhotoshopResources.ResourceID.iptcDigest) == stale
        )
    }

    @Test("JPEG: EXIF and XMP added to a file with neither, after APP0, XMP after EXIF")
    func inserted() throws {
        let original = Writer.JPEG(
            segments: [Writer.app0(), (0xDB, [0] + Array(repeating: 1, count: 64))]
        ).bytes()
        let rewritten = try Self.rewrite(original, from: PhotoDetails()) {
            $0.title = "A title"
            $0.dateTaken = PhotoDate(year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9)
        }
        let file = try JPEGMetadataFile(rewritten.bytes)
        #expect(file.segments.map(\.marker) == [0xE0, 0xE1, 0xE1, 0xDB])
        #expect(file.segments[1] == file.exifSegment)
        #expect(file.segments[2] == file.xmpSegment)
        #expect(file.copies.iptc == nil, "IPTC is not made for a file that has none")
    }

    @Test(
        "JPEG: the multi-picture index follows the head, when the grown segment is before it or after it"
    )
    func multiPicture() throws {
        let second = [0xFF, 0xD8, 0xFF, 0xE1, 0x00, 0x04, 0x01, 0x02] + Writer.JPEG.scan
        for xmpFirst in [true, false] {
            var jpeg = Writer.JPEG(
                segments: [Writer.app0(), Writer.exif(Writer.cameraTIFF().bytes())],
                second: second
            )
            let index = (UInt8(0xE2), Writer.mpf(pictures: [(0, 0), (0, 0)]))
            let xmp = Writer.xmp(Writer.packet(""))
            jpeg.segments += xmpFirst ? [xmp, index] : [index, xmp]
            let original = jpeg.withMultiPictureIndex()
            let rewritten = try Self.rewrite(original) { $0.title = String(
                repeating: "A long title. ",
                count: 40
            ) }
            let new = try JPEGMetadataFile(rewritten.bytes)
            #expect(
                JPEGMetadataWrite.readsAsWritten(
                    new,
                    original: try JPEGMetadataFile(original),
                    copies: rewritten.copies
                )
            )
            // The second picture is where the new index says: at its offset from the index's header.
            let segment = try #require(new.mpfSegment)
            let tiffStart = segment.payload.lowerBound + JPEGMetadataFile.mpfHeader.count
            let block = try EXIFBlock(Array(new.bytes[tiffStart..<segment.range.upperBound]))
            let entries = block.value(of: try #require(block.entry(0xB002, in: .primary)))
            let firstSize = Int(EXIFBlock.uint32(entries, at: 4, .bigEndian))
            let offset = Int(EXIFBlock.uint32(entries, at: 24, .bigEndian))
            #expect(firstSize == rewritten.bytes.count - second.count, "xmp first: \(xmpFirst)")
            #expect(Array(new.bytes[(tiffStart + offset)...]) == second, "xmp first: \(xmpFirst)")
        }
    }

    @Test(
        "JPEG: an XMP packet too large for a segment gives up its padding, and past that is refused"
    )
    func tooLarge() throws {
        let original = Self.phoneJPEG().bytes()
        let fits = try Self.rewrite(original) { $0.caption = String(repeating: "c", count: 64_000) }
        #expect(try JPEGMetadataFile(fits.bytes).xmpSegment.map(\.range.count) ?? 0 <= 65537)
        #expect(throws: PhotoEditRefusal.tooLarge) {
            try Self.rewrite(original) { $0.caption = String(repeating: "c", count: 70_000) }
        }
    }

    @Test("A file that is neither a JPEG nor a HEIC, or whose head does not read, is refused")
    func unsupported() throws {
        #expect(throws: PhotoEditRefusal.unsupportedFormat) {
            try Self.rewrite(Array("\u{89}PNG\r\n\u{1A}\n".utf8) + Array(repeating: 0, count: 40)) { $0.title = "A" }
        }
        #expect(throws: PhotoEditRefusal.unsupportedFormat) {
            try Self.rewrite([0xFF, 0xD8, 0xFF, 0xE1, 0xFF, 0xFF, 0x00]) { $0.title = "A" }
        }
        #expect(PhotoMetadataWrite.format(of: Writer.HEIF().bytes()) == .heif)
        let avif = Writer.HEIF.box(
            "ftyp",
            Array("avif".utf8) + [0, 0, 0, 0] + Array("mif1avif".utf8)
        )
        #expect(PhotoMetadataWrite.format(of: avif) == nil, "not written until probed")
    }

    @Test("An edit that changes nothing in the file writes nothing")
    func unchanged() throws {
        let bytes = Self.phoneJPEG().bytes()
        let original = Self.cameraDetails()
        #expect(
            try PhotoMetadataWrite.rewrite(
                bytes,
                edited: PhotoMetadata(original),
                original: original
            ) == nil
        )
    }
}
