import Foundation
import Testing

@testable import DirnexCore

/// A HEIC's new EXIF and XMP items written into the file (PLAN.md §M46 ▸ Slice 5): `meta` built again
/// around them, every other item's bytes kept where its new location says.
@Suite("Photo file write: HEIC")
struct PhotoHEIFWriteTests {
    private typealias Case = PhotoFileWriteTests
    private typealias Writer = PhotoTestWriter

    // MARK: - HEIF

    @Test(
        "HEIC: the EXIF item rewritten after the end, every other item's bytes where its new location says"
    )
    func heif() throws {
        let heif = Writer.HEIF(exif: Writer.cameraTIFF().bytes(), xmp: Writer.packet(""))
        let original = heif.bytes()
        let rewritten = try Case.rewrite(original) {
            $0.location = PhotoLocation(latitude: 48.858370, longitude: 2.294481)
            $0.title = "New title"
        }
        #expect(rewritten.format == .heif)
        let old = try HEIFMetadataFile(original)
        let new = try HEIFMetadataFile(rewritten.bytes)
        for id: UInt32 in [1, 4, 5] {
            #expect(new.data(of: id) == old.data(of: id), "item \(id)")
        }
        #expect(new.copies == rewritten.copies)
        #expect(new.exifItem?.id == 2 && new.xmpItem?.id == 3, "the same items, not new ones")
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: original,
                rewritten: rewritten
            )
        )
        // The old EXIF and XMP bytes are cleared, so a place taken away is gone from the file.
        let oldRanges = try #require(old.fileRanges(of: 2)) + (try #require(old.fileRanges(of: 3)))
        let shift = new.meta.range.count - old.meta.range.count
        for range in oldRanges {
            #expect(
                new.bytes[(range.lowerBound + shift)..<(range.upperBound + shift)].allSatisfy { $0 == 0 }
            )
        }
        let block = try EXIFBlock(try #require(new.copies.exif))
        #expect(block.text(PhotoEXIFEdit.GPSTag.latitudeRef, in: .gps) == "N")
        #expect(block.entry(0x927C, in: .exif).map(block.value(of:)) == Writer.makerNote)
    }

    @Test(
        "HEIC: an XMP item made for a primary picture that has none, linked to it, the thumbnail's left alone"
    )
    func heifNewXMP() throws {
        let original = Writer.HEIF(exif: Writer.cameraTIFF().bytes()).bytes()
        let rewritten = try Case.rewrite(original) { $0.keywords = ["one", "two"] }
        let new = try HEIFMetadataFile(rewritten.bytes)
        let item = try #require(new.xmpItem)
        #expect(item.id == 6)
        #expect(item.type == "mime" && item.contentType == HEIFMetadataFile.xmpContentType)
        #expect(
            new.references.contains { $0.type == "cdsc" && $0.from == 6 && $0.to == [new.primary] }
        )
        #expect(new.references.contains { $0.type == "cdsc" && $0.from == 5 && $0.to == [4] })
        #expect(try XMPPacket(try #require(new.copies.xmp)).list(.subject) == ["one", "two"])
        #expect(
            new.copies.exif == (try HEIFMetadataFile(original)).copies.exif,
            "EXIF holds no keywords"
        )
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: original,
                rewritten: rewritten
            )
        )
    }

    @Test(
        "HEIC: an EXIF item made where there was none, with its offset header",
        arguments: [UInt8(0), 1]
    )
    func heifNewEXIF(ilocVersion: UInt8) throws {
        let original = Writer.HEIF(ilocVersion: ilocVersion).bytes()
        let rewritten = try Case.rewrite(original, from: PhotoDetails()) {
            $0.dateTaken = PhotoDate(year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9)
        }
        let new = try HEIFMetadataFile(rewritten.bytes)
        let item = try #require(new.exifItem)
        let data = try #require(new.data(of: item.id))
        #expect(data.starts(with: [0, 0, 0, 6] + JPEGMetadataFile.exifHeader))
        #expect(new.layout.version == ilocVersion)
        #expect(
            try EXIFBlock(try #require(new.copies.exif)).text(
                PhotoEXIFEdit.Tag.dateTimeOriginal,
                in: .exif
            )
                == "2024:05:06 07:08:09"
        )
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: original,
                rewritten: rewritten
            )
        )
    }

    @Test("HEIC: a picture sequence, or EXIF kept inside `meta`, is refused")
    func heifRefused() throws {
        #expect(throws: PhotoEditRefusal.unsupportedLayout) {
            try Case.rewrite(Writer.HEIF(exif: Writer.cameraTIFF().bytes(), withMovie: true).bytes()) {
                $0.title = "A"
            }
        }
        #expect(throws: PhotoEditRefusal.unsupportedLayout) {
            try Case.rewrite(
                Writer.HEIF(exif: Writer.cameraTIFF().bytes(), exifInItemData: true).bytes()
            ) {
                $0.dateTaken = PhotoDate(year: 2024, month: 5, day: 6)
            }
        }
    }
}
