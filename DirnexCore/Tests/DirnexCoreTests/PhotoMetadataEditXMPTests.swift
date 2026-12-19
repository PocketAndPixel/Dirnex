import Foundation
import Testing

@testable import DirnexCore

/// An edit of a photo's metadata in its XMP packet and its IPTC records (PLAN.md §M46 ▸ Slice 5), the
/// two copies beside EXIF that ImageIO reconciles.
@Suite("Photo metadata edit: XMP and IPTC")
struct PhotoMetadataEditXMPTests {
    private typealias Case = PhotoMetadataEditTests
    private typealias Writer = PhotoTestWriter

    // MARK: - XMP

    @Test("XMP: every field written, the dates it holds moved, other namespaces kept")
    func xmpFields() throws {
        let packet = Writer.packet(
            "<vendor:Thing>kept</vendor:Thing>",
            attributes: #"photoshop:DateCreated="2020-01-02T03:04:05" xmp:CreateDate="2020-01-02T03:04:05" "#
                + #"xmp:ModifyDate="2021-01-01T00:00:00" xmp:Rating="2""#
        )
        var original = PhotoDetails()
        original.dateTaken = Case.oldDate
        original.rating = 2
        let new = try Case.edit(PhotoMetadataCopies(xmp: Data(packet.utf8)), from: original) {
            $0.dateTaken = Case.newDate
            $0.title = "A title"
            $0.keywords = ["one", "twö"]
            $0.rating = nil
        }
        let xmp = try XMPPacket(try #require(new.xmp))
        #expect(xmp.text(.dateCreated) == "2024-05-06T07:08:09+02:00")
        #expect(xmp.text(.createDate) == "2024-05-06T07:08:09+02:00", "it was equal, so it follows")
        #expect(
            xmp.text(
                XMPPacket.Property(
                    namespace: XMPPacket.Namespace.xmp,
                    prefix: "xmp",
                    name: "ModifyDate"
                )
            )
                == "2021-01-01T00:00:00"
        )
        #expect(xmp.text(.title) == "A title")
        #expect(xmp.list(.subject) == ["one", "twö"])
        #expect(!xmp.contains(.rating))
        #expect(
            xmp.text(
                XMPPacket.Property(
                    namespace: "http://example.com/vendor/1.0/",
                    prefix: "vendor",
                    name: "Thing"
                )
            )
                == "kept"
        )
        #expect(new.exif != nil, "the date goes into EXIF too, which ImageIO reads first")
    }

    @Test(
        "XMP: a field's other names, the PDF schema's and the TIFF schema's, follow where the packet has them"
    )
    func otherNames() throws {
        let names = [
            ("pdf", "Title"), ("pdf", "Subject"), ("pdf", "Author"), ("tiff", "Artist"),
            ("tiff", "ImageDescription"), ("tiff", "Copyright")
        ]
        let packet = Writer.packet(
            names.map { "<\($0.0):\($0.1)>Old</\($0.0):\($0.1)>" }.joined(),
            attributes: #"xmlns:pdf="http://ns.adobe.com/pdf/1.3/" xmlns:tiff="http://ns.adobe.com/tiff/1.0/""#
        )
        var original = PhotoDetails()
        original.title = "Old"
        original.caption = "Old"
        original.creators = ["Old"]
        original.copyright = "Old"
        func edited(_ packet: String, _ change: (inout PhotoMetadata) -> Void) throws -> [String?] {
            let new = try Case.edit(
                PhotoMetadataCopies(xmp: Data(packet.utf8)),
                from: original,
                change
            )
            let xmp = try XMPPacket(try #require(new.xmp))
            return names.map { prefix, name in
                let namespace = prefix == "pdf" ? XMPPacket.Namespace.pdf : XMPPacket.Namespace.tiff
                return xmp.text(XMPPacket.Property(namespace: namespace, prefix: prefix, name: name))
            }
        }
        let new = try edited(packet) {
            $0.title = "T"
            $0.caption = "D"
            $0.creators = ["Ann", "Bob"]
            $0.copyright = "C"
        }
        #expect(new == ["T", "D", "Ann; Bob", "Ann; Bob", "D", "C"])
        #expect(try edited(packet) { $0 = PhotoMetadata() } == Array(repeating: nil, count: 6))
        #expect(try edited(packet) { $0.keywords = ["one"] } == Array(repeating: "Old", count: 6))
        #expect(try edited(Writer.packet("")) { $0.title = "T" } == Array(repeating: nil, count: 6))
    }

    /// ImageIO writes these where a picture's EXIF has its offsets, and reads one left there as the new
    /// date's where EXIF has none (probed 2026-12-19).
    @Test(
        "XMP: the offsets beside the dates follow them: the new one's, none for a date without, or gone"
    )
    func xmpOffsets() throws {
        let packet = Writer.packet(
            "",
            attributes: #"photoshop:DateCreated="2020-01-02T03:04:05" "#
                + #"xmp:CreateDate="2020-01-02T03:04:05" exif:OffsetTimeOriginal="+05:00" "#
                + #"exif:OffsetTimeDigitized="+05:00" exif:OffsetTime="+05:00""#
        )
        var original = PhotoDetails()
        original.dateTaken = Case.oldDate
        func edited(_ packet: String, _ date: PhotoDate?) throws -> [String?] {
            let new = try Case.edit(PhotoMetadataCopies(xmp: Data(packet.utf8)), from: original) {
                $0.dateTaken = date
            }
            let xmp = try XMPPacket(try #require(new.xmp))
            let modified = XMPPacket.Property(
                namespace: XMPPacket.Namespace.exif, prefix: "exif", name: "OffsetTime"
            )
            return [.offsetTimeOriginal, .offsetTimeDigitized, modified].map(xmp.text)
        }
        #expect(try edited(packet, Case.newDate) == ["+02:00", "+02:00", "+05:00"])
        let plain = PhotoDate(year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9)
        #expect(try edited(packet, plain) == [nil, nil, "+05:00"])
        #expect(try edited(packet, nil) == [nil, nil, "+05:00"])
        // A date digitized at another time keeps its own offset.
        let scanned = packet.replacingOccurrences(
            of: #"CreateDate="2020-01-02"#, with: #"CreateDate="2021-03-04"#
        )
        #expect(try edited(scanned, Case.newDate) == ["+02:00", "+05:00", "+05:00"])
    }

    @Test("XMP: a place replaces every GPS property, and a cleared one removes them")
    func xmpPlace() throws {
        let packet = Writer.packet(
            "<exif:GPSTimeStamp>2020-01-02T03:04:05Z</exif:GPSTimeStamp>",
            attributes: #"exif:GPSLatitude="51,30.0000N" exif:GPSLongitude="0,7.6500W""#
        )
        var original = PhotoDetails()
        original.location = PhotoLocation(latitude: 51.5, longitude: -0.1275)
        let placed = try Case.edit(PhotoMetadataCopies(xmp: Data(packet.utf8)), from: original) {
            $0.location = PhotoLocation(latitude: 48.858370, longitude: -2.294481)
        }
        let xmp = try XMPPacket(try #require(placed.xmp))
        #expect(xmp.text(.gpsLatitude) == "48,51.502200N")
        #expect(xmp.text(.gpsLongitude) == "2,17.668860W")
        #expect(
            !xmp.contains(
                XMPPacket.Property(
                    namespace: XMPPacket.Namespace.exif,
                    prefix: "exif",
                    name: "GPSTimeStamp"
                )
            )
        )
        let cleared = try Case.edit(PhotoMetadataCopies(xmp: Data(packet.utf8)), from: original) { $0.location = nil }
        #expect(
            try !XMPPacket(try #require(cleared.xmp)).contains(
                namespace: XMPPacket.Namespace.exif,
                namePrefix: "GPS"
            )
        )
    }

    @Test("XMP: a language alternative keeps its other languages")
    func alternatives() throws {
        let packet = Writer.packet(
            #"<dc:title><rdf:Alt><rdf:li xml:lang="x-default">Old</rdf:li><rdf:li xml:lang="fr-FR">Vieux</rdf:li>"#
                + "</rdf:Alt></dc:title>"
        )
        var original = PhotoDetails()
        original.title = "Old"
        let new = try Case.edit(PhotoMetadataCopies(xmp: Data(packet.utf8)), from: original) { $0.title = "New" }
        let data = try #require(new.xmp)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(try XMPPacket(Data(text.utf8)).text(.title) == "New")
        #expect(text.contains("Vieux"))
    }

    @Test("XMP: words cleared in a file without a packet make none")
    func nothingToSay() throws {
        var original = PhotoDetails()
        original.title = "Old"
        let new = try Case.edit(PhotoMetadataCopies(), from: original) { $0.title = nil }
        #expect(new == PhotoMetadataCopies())
    }

    @Test("A damaged XMP packet is refused")
    func damagedXMP() {
        #expect(throws: PhotoMetadataEdit.Refusal.damagedXMP) {
            try Case.edit(PhotoMetadataCopies(xmp: Data("<x:xmpmeta".utf8)), from: PhotoDetails()) { $0.title = "A" }
        }
    }

    // MARK: - IPTC

    @Test("IPTC: the records the edit names replaced in place, the rest byte for byte")
    func iptc() throws {
        let records = Writer.records([
            (5, "Old title"),
            (25, "one"),
            (25, "two"),
            (55, "20200102"),
            (60, "030405"),
            (62, "20200102"),
            (63, "030405"),
            (101, "Country")
        ])
        var original = PhotoDetails()
        original.title = "Old title"
        original.keywords = ["one", "two"]
        original.dateTaken = Case.oldDate
        let new = try Case.edit(PhotoMetadataCopies(iptc: records), from: original) {
            $0.title = "New title"
            $0.keywords = ["three"]
            $0.dateTaken = Case.newDate
        }
        let read = try IPTCRecords(try #require(new.iptc))
        #expect(read.texts(IPTCRecords.Number.title) == ["New title"])
        #expect(read.texts(IPTCRecords.Number.keyword) == ["three"])
        #expect(read.texts(IPTCRecords.Number.dateCreated) == ["20240506"])
        #expect(read.texts(IPTCRecords.Number.timeCreated) == ["070809+0200"])
        #expect(read.texts(IPTCRecords.Number.digitalCreationTime) == ["070809+0200"])
        #expect(read.texts(101) == ["Country"])
        #expect(read.dataSets.map(\.number) == [0, 5, 25, 55, 60, 62, 63, 101], "in their places")
    }

    @Test("IPTC: a cleared date takes the digital creation date too, even where it differed")
    func iptcDateCleared() throws {
        let records = Writer.records(
            [(55, "20200102"), (60, "030405"), (62, "20200102"), (63, "031000")]
        )
        var original = PhotoDetails()
        original.dateTaken = Case.oldDate
        let new = try Case.edit(PhotoMetadataCopies(iptc: records), from: original) { $0.dateTaken = nil }
        let read = try IPTCRecords(try #require(new.iptc))
        for number in [IPTCRecords.Number.dateCreated, 60, 62, 63] {
            #expect(!read.contains(number))
        }
    }

    @Test(
        "IPTC: text past ASCII in Latin-1 records turns the block to UTF-8, the old text kept as it read"
    )
    func iptcUTF8() throws {
        let records = Writer.records([(5, "Café"), (120, "Old")])
        var original = PhotoDetails()
        original.title = "Café"
        original.caption = "Old"
        let new = try Case.edit(PhotoMetadataCopies(iptc: records), from: original) { $0.caption = "Łódź" }
        let read = try IPTCRecords(try #require(new.iptc))
        #expect(read.isUTF8)
        #expect(read.texts(IPTCRecords.Number.title) == ["Café"])
        #expect(read.texts(IPTCRecords.Number.caption) == ["Łódź"])
    }

    @Test("IPTC records and Photoshop's resources read and write back byte for byte")
    func iptcRoundTrip() throws {
        let records = Writer.records([(5, "Title"), (25, "one")], utf8: true)
        #expect(try IPTCRecords(records).bytes == records)
        let (_, payload) = Writer.photoshop(records)
        let resources = try #require(PhotoshopResources(payload: payload))
        #expect(resources.payload == payload)
        #expect(resources.data(PhotoshopResources.ResourceID.iptc) == records)
        #expect(throws: IPTCRecords.Failure.damaged) { try IPTCRecords([0x1C, 2, 5, 0, 200, 65]) }
    }
}
