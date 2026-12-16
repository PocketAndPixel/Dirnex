import Foundation
import Testing

@testable import DirnexCore

/// An edit of a photo's metadata written into every copy the file keeps of each field (PLAN.md §M46 ▸
/// Slice 5): EXIF, XMP and IPTC, as ImageIO reconciles them (probed 2026-12-16).
@Suite("Photo metadata edit")
struct PhotoMetadataEditTests {
    private typealias Writer = PhotoTestWriter
    private typealias Tag = PhotoEXIFEdit.Tag

    static let newDate = PhotoDate(
        year: 2024,
        month: 5,
        day: 6,
        hour: 7,
        minute: 8,
        second: 9,
        utcOffset: 7200
    )
    static let oldDate = PhotoDate(
        year: 2020,
        month: 1,
        day: 2,
        hour: 3,
        minute: 4,
        second: 5
    )

    /// What ImageIO reads of the camera's block.
    private static func cameraDetails() -> PhotoDetails {
        var details = PhotoDetails()
        details.orientation = 6
        details.dateTaken = oldDate
        details.location = PhotoLocation(latitude: 51.5, longitude: -0.1275)
        details.caption = "An old caption"
        details.creators = ["Old Artist"]
        return details
    }

    static func edit(
        _ copies: PhotoMetadataCopies,
        from original: PhotoDetails,
        _ change: (inout PhotoMetadata) -> Void
    ) throws -> PhotoMetadataCopies {
        var edited = PhotoMetadata(original)
        change(&edited)
        return try PhotoMetadataEdit.apply(edited, original: original, to: copies)
    }

    // MARK: - EXIF

    @Test(
        "A date taken lands in EXIF with its offset, and the digitized date, equal before, follows"
    )
    func dateFollows() throws {
        let copies = PhotoMetadataCopies(exif: Writer.cameraTIFF().bytes())
        let new = try Self.edit(copies, from: Self.cameraDetails()) { $0.dateTaken = Self.newDate }
        let block = try EXIFBlock(try #require(new.exif))
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(block.text(Tag.offsetTimeOriginal, in: .exif) == "+02:00")
        #expect(block.text(Tag.dateTimeDigitized, in: .exif) == "2024:05:06 07:08:09")
        #expect(block.text(Tag.offsetTimeDigitized, in: .exif) == "+02:00")
        #expect(new.xmp == nil, "a date alone makes no XMP")
    }

    @Test("A digitized date that differed from the date taken is left as it was")
    func dateDoesNotFollow() throws {
        var tiff = Writer.cameraTIFF()
        tiff.exif?.removeAll { $0.0 == Tag.dateTimeDigitized }
        tiff.exif?.append((Tag.dateTimeDigitized, .ascii("2020:03:04 05:06:07")))
        let new = try Self.edit(PhotoMetadataCopies(exif: tiff.bytes()), from: Self.cameraDetails()) {
            $0.dateTaken = Self.newDate
        }
        let block = try EXIFBlock(try #require(new.exif))
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(block.text(Tag.dateTimeDigitized, in: .exif) == "2020:03:04 05:06:07")
        #expect(block.entry(Tag.offsetTimeDigitized, in: .exif) == nil)
    }

    @Test("A date cleared takes the digitized date with it, or that would read as the date taken")
    func dateCleared() throws {
        let new = try Self.edit(
            PhotoMetadataCopies(exif: Writer.cameraTIFF().bytes()),
            from: Self.cameraDetails()
        ) {
            $0.dateTaken = nil
        }
        let block = try EXIFBlock(try #require(new.exif))
        for tag in [Tag.dateTimeOriginal, Tag.dateTimeDigitized, Tag.offsetTimeOriginal] {
            #expect(block.entry(tag, in: .exif) == nil)
        }
        #expect(block.entry(0x927C, in: .exif) != nil, "the maker note stays")
    }

    @Test(
        "A place: a new GPS record in degrees, minutes and seconds, with its hemispheres and height"
    )
    func place() throws {
        let new = try Self.edit(
            PhotoMetadataCopies(exif: Writer.cameraTIFF().bytes()),
            from: Self.cameraDetails()
        ) {
            $0.location = PhotoLocation(latitude: -33.856784, longitude: 151.215297, altitude: -12.5)
        }
        let block = try EXIFBlock(try #require(new.exif))
        #expect(block.text(PhotoEXIFEdit.GPSTag.latitudeRef, in: .gps) == "S")
        #expect(block.text(PhotoEXIFEdit.GPSTag.longitudeRef, in: .gps) == "E")
        let latitude = block.rationals(PhotoEXIFEdit.GPSTag.latitude, in: .gps)
        #expect(latitude.count == 3)
        #expect(abs(latitude[0] + latitude[1] / 60 + latitude[2] / 3600 - 33.856784) < 1e-7)
        #expect(block.integer(PhotoEXIFEdit.GPSTag.altitudeRef, in: .gps) == 1)
        #expect(block.rationals(PhotoEXIFEdit.GPSTag.altitude, in: .gps) == [12.5])
        #expect(block.entry(0x001D, in: .gps) == nil, "the old record's date stamp is gone")
    }

    @Test("A place cleared takes the whole GPS record away")
    func placeCleared() throws {
        let new = try Self.edit(
            PhotoMetadataCopies(exif: Writer.cameraTIFF().bytes()),
            from: Self.cameraDetails()
        ) {
            $0.location = nil
        }
        #expect(try EXIFBlock(try #require(new.exif)).directories[.gps] == nil)
    }

    @Test(
        "Words: EXIF's caption and artist change where the file has them, and its copyright is not added"
    )
    func exifWords() throws {
        let new = try Self.edit(
            PhotoMetadataCopies(exif: Writer.cameraTIFF().bytes()),
            from: Self.cameraDetails()
        ) {
            $0.caption = "A new caption"
            $0.creators = ["Ann Smith", "Bob Jones"]
            $0.copyright = "© 2026 Example"
        }
        let block = try EXIFBlock(try #require(new.exif))
        #expect(block.text(Tag.imageDescription, in: .primary) == "A new caption")
        #expect(block.text(Tag.artist, in: .primary) == "Ann Smith; Bob Jones")
        #expect(block.entry(Tag.copyright, in: .primary) == nil)
        let xmp = try XMPPacket(try #require(new.xmp))
        #expect(xmp.text(.rights) == "© 2026 Example")
        #expect(xmp.list(.creator) == ["Ann Smith", "Bob Jones"])
    }

    @Test("A file with no EXIF: none made for words, one made for a date, carrying the orientation")
    func noEXIF() throws {
        var details = PhotoDetails()
        details.orientation = 8
        let words = try Self.edit(PhotoMetadataCopies(), from: details) { $0.title = "A title" }
        #expect(words.exif == nil)
        #expect(try XMPPacket(try #require(words.xmp)).text(.title) == "A title")
        let dated = try Self.edit(PhotoMetadataCopies(), from: details) { $0.dateTaken = Self.newDate }
        let block = try EXIFBlock(try #require(dated.exif))
        #expect(block.integer(Tag.orientation, in: .primary) == 8)
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(block.entry(Tag.exifVersion, in: .exif) != nil)
    }

    @Test("A damaged EXIF is refused when the edit needs it, and left alone when it does not")
    func damagedEXIF() throws {
        let copies = PhotoMetadataCopies(exif: Array("garbage".utf8))
        #expect(throws: PhotoMetadataEdit.Refusal.damagedEXIF) {
            try Self.edit(copies, from: PhotoDetails()) { $0.dateTaken = Self.newDate }
        }
        let new = try Self.edit(copies, from: PhotoDetails()) { $0.keywords = ["one"] }
        #expect(new.exif == copies.exif)
    }

    @Test("An edit that changes nothing changes no copy")
    func unchanged() throws {
        let copies = PhotoMetadataCopies(
            exif: Writer.cameraTIFF().bytes(),
            xmp: Data(Writer.packet("").utf8)
        )
        #expect(try Self.edit(copies, from: Self.cameraDetails()) { _ in } == copies)
    }

    // MARK: - Words for dates and places

    @Test("Dates and coordinates in XMP's and IPTC's words")
    func texts() throws {
        let date = try #require(Self.newDate)
        #expect(PhotoMetadataEdit.xmpText(date) == "2024-05-06T07:08:09+02:00")
        #expect(PhotoMetadataEdit.iptcTime(date) == "070809+0200")
        #expect(PhotoMetadataEdit.xmpDate("2024-05-06T07:08:09.25-05:30") == PhotoDate(
            year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9, utcOffset: -19800
        ))
        #expect(PhotoMetadataEdit.xmpDate("2024-05-06T07:08Z")?.utcOffset == 0)
        #expect(PhotoMetadataEdit.xmpDate("2024-05-06")?.hour == nil)
        #expect(PhotoMetadataEdit.xmpDate("yesterday") == nil)
        #expect(
            PhotoMetadataEdit.xmpCoordinate(-0.1275, positive: "E", negative: "W") == "0,7.650000W"
        )
    }
}
