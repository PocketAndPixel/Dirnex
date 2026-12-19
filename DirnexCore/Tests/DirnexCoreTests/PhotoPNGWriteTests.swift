import Foundation
import Testing

@testable import DirnexCore

/// A PNG's new metadata written into its chunks with every other chunk kept (PLAN.md §M46 ▸ Slice 11), as
/// ImageIO reads them (probed 2026-12-19): nothing after the picture's data, and one copy of a kind.
@Suite("Photo PNG write")
struct PhotoPNGWriteTests {
    private typealias Writer = PhotoTestWriter
    private typealias Tag = PhotoEXIFEdit.Tag

    private static let newDate = PhotoDate(
        year: 2004, month: 4, day: 4, hour: 4, minute: 4, second: 4, utcOffset: 14400
    )

    /// The rewritten file, checked as a save checks it: nothing but the edit differs.
    private static func rewrite(
        _ png: Writer.PNG,
        from original: PhotoDetails = PhotoDetails(),
        _ change: (inout PhotoMetadata) -> Void
    ) throws -> PNGMetadataFile {
        let bytes = png.bytes()
        let rewritten = try PhotoFileWriteTests.rewrite(bytes, from: original, change)
        #expect(rewritten.format == .png)
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: bytes,
                rewritten: rewritten
            )
        )
        let file = try PNGMetadataFile(rewritten.bytes)
        for chunk in file.chunks {
            let body = Data(file.bytes[(chunk.range.lowerBound + 4)..<(chunk.range.upperBound - 4)])
            let stored = EXIFBlock.uint32(file.bytes, at: chunk.range.upperBound - 4, .bigEndian)
            #expect(CRC32.checksum(of: body) == stored, "\(chunk.type)'s checksum")
        }
        return file
    }

    private static func types(_ file: PNGMetadataFile) -> [String] {
        file.chunks.map(\.type)
    }

    private static func saying(_ file: PNGMetadataFile, _ keyword: String) -> [String] {
        file.texts.sorted { $0.key < $1.key }.map(\.value).filter { $0.keyword == keyword }
            .map { String(bytes: $0.value, encoding: .utf8) ?? "" }
    }

    @Test(
        "A file with neither gets EXIF for the date and XMP for the words, before Apple's index of its data"
    )
    func added() throws {
        let png = Writer.PNG(
            head: [PNGMetadataFile.chunk("pHYs", Array(repeating: 2, count: 9))],
            tail: [PNGMetadataFile.chunk("tIME", [7, 0xE0, 1, 2, 3, 4, 5])],
            hasDataIndex: true, trailing: Array("after the end".utf8)
        )
        let file = try Self.rewrite(png) {
            $0.title = "A title"
            $0.dateTaken = Self.newDate
        }
        #expect(Self.types(file) == [
            "IHDR", "pHYs", "eXIf", "iTXt", "iDOT", "IDAT", "IDAT", "tIME", "IEND"
        ])
        let block = try EXIFBlock(try #require(file.exif?.bytes))
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2004:04:04 04:04:04")
        #expect(block.text(Tag.offsetTimeOriginal, in: .exif) == "+04:00")
        #expect(try XMPPacket(try #require(file.copies.xmp)).text(.title) == "A title")
        #expect(Array(file.trailing) == Array("after the end".utf8))
        #expect(file.texts.count == 1, "no Title or Creation Time is made for a file without one")
    }

    @Test("An animation's first frame keeps its control chunk beside its data")
    func animation() throws {
        let png = Writer.PNG(head: [
            PNGMetadataFile.chunk("acTL", Array(repeating: 0, count: 8)),
            PNGMetadataFile.chunk("fcTL", Array(repeating: 0, count: 26))
        ])
        let file = try Self.rewrite(png) { $0.caption = "A caption" }
        #expect(Self.types(file) == ["IHDR", "acTL", "iTXt", "fcTL", "IDAT", "IDAT", "IEND"])
    }

    @Test(
        "The chunks it has are replaced where they were, and a credential beside them is kept as it was"
    )
    func replaced() throws {
        let credential = PNGMetadataFile.chunk("caBX", Array("a signed claim".utf8))
        let packet = Writer.packet("<vendor:Thing>kept</vendor:Thing>")
        let png = Writer.PNG(head: [
            credential, Writer.xmpChunk(packet, compressed: true),
            PNGMetadataFile.chunk("eXIf", Writer.cameraTIFF().bytes()),
            PNGMetadataFile.chunk("gAMA", [0, 0, 0xB1, 0x8F])
        ])
        let file = try Self.rewrite(png, from: PhotoFileWriteTests.cameraDetails()) {
            $0.title = "New title"
            $0.caption = "A new caption, longer than the one that was there"
            $0.location = PhotoLocation(latitude: 48.85837, longitude: 2.294481)
        }
        #expect(Self.types(file) == ["IHDR", "caBX", "iTXt", "eXIf", "gAMA", "IDAT", "IDAT", "IEND"])
        #expect(Array(file.bytes[file.chunks[1].range]) == credential)
        let xmp = try #require(file.copies.xmp)
        #expect(try XMPPacket(xmp).text(.title) == "New title")
        #expect(
            String(data: xmp, encoding: .utf8)?.contains("<vendor:Thing>kept</vendor:Thing>") == true
        )
        let block = try EXIFBlock(try #require(file.exif?.bytes))
        #expect(
            block.text(Tag.imageDescription, in: .primary)
                == "A new caption, longer than the one that was there"
        )
        #expect(block.text(0x0110, in: .primary) == "Camera One")
        #expect(block.rationals(0x0002, in: .gps).first == 48)
        let note = try #require(block.entry(0x927C, in: .exif))
        #expect(block.value(of: note) == Writer.makerNote)
    }

    @Test(
        "ImageMagick's hexadecimal profiles stay profiles, with the prefix they had",
        arguments: [true, false]
    )
    func profiles(hasPrefix: Bool) throws {
        let exif = (hasPrefix ? PNGMetadataFile.exifPrefix : []) + Writer.cameraTIFF().bytes()
        let png = Writer.PNG(head: [
            Writer.rawProfile("exif", exif),
            Writer.rawProfile("xmp", Array(Writer.packet("").utf8)),
            Writer.rawProfile("icc", Array(repeating: 9, count: 50))
        ])
        let file = try Self.rewrite(png, from: PhotoFileWriteTests.cameraDetails()) {
            $0.title = "New title"
            $0.dateTaken = Self.newDate
        }
        #expect(Self.types(file) == ["IHDR", "tEXt", "tEXt", "zTXt", "IDAT", "IDAT", "IEND"])
        #expect(file.exif?.form == .profile(prefix: hasPrefix ? PNGMetadataFile.exifPrefix : []))
        let block = try EXIFBlock(try #require(file.exif?.bytes))
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2004:04:04 04:04:04")
        #expect(file.xmp?.form == .profile(prefix: []))
        #expect(try XMPPacket(try #require(file.copies.xmp)).text(.title) == "New title")
    }

    @Test(
        "The texts it has say the new values, wherever they stand, and a second one of a keyword goes"
    )
    func texts() throws {
        let png = Writer.PNG(head: [
            Writer.text("Title", "Old"), Writer.compressedText("Description", "Old words"),
            Writer.text("Title", "Older"), Writer.text("Author", "Someone"),
            Writer.text("Artist", "Someone"), Writer.text("Comment", "Made by hand")
        ], tail: [Writer.text("Creation Time", "06/05/13"), Writer.text("Copyright", "Old")])
        let file = try Self.rewrite(png) {
            $0.title = "Zürich"
            $0.caption = "New words"
            $0.creators = ["Ann Smith", "Bob Jones"]
            $0.copyright = "2024 Ann"
            $0.dateTaken = Self.newDate
        }
        #expect(Self.saying(file, "Title") == ["Zürich"])
        #expect(
            file.texts.values.first { $0.keyword == "Title" }?.kind == .international,
            "UTF-8 says so"
        )
        #expect(Self.saying(file, "Description") == ["New words"])
        #expect(file.texts.values.first { $0.keyword == "Description" }?.kind == .plain)
        #expect(Self.saying(file, "Author") == ["Ann Smith; Bob Jones"])
        #expect(Self.saying(file, "Artist") == ["Ann Smith; Bob Jones"])
        #expect(Self.saying(file, "Copyright") == ["2024 Ann"])
        #expect(Self.saying(file, "Creation Time") == ["Sun, 04 Apr 2004 04:04:04 +0400"])
        #expect(Self.saying(file, "Comment") == ["Made by hand"])
    }

    @Test("A field cleared takes its text away, and makes no XMP to say nothing in")
    func cleared() throws {
        var original = PhotoDetails()
        original.title = "Old"
        original.creators = ["Someone"]
        let png = Writer.PNG(head: [Writer.text("Title", "Old"), Writer.text("Author", "Someone")])
        let file = try Self.rewrite(png, from: original) { $0.title = nil }
        #expect(Self.types(file) == ["IHDR", "tEXt", "IDAT", "IDAT", "IEND"])
        #expect(Self.saying(file, "Author") == ["Someone"])
    }

    @Test("What ImageMagick repeats of the EXIF goes with the field it repeats, and only with it")
    func echoes() throws {
        let png = Writer.PNG(tail: [
            Writer.text("exif:DateTimeOriginal", "2020:01:02 03:04:05"),
            Writer.text("exif:GPSLatitude", "51/1, 30/1, 0/1"), Writer.text("dc:title", "Old"),
            Writer.text("date:create", "2020-01-02T03:04:05+00:00")
        ])
        let dated = try Self.rewrite(png) { $0.dateTaken = Self.newDate }
        #expect(
            Set(dated.texts.values.map(\.keyword)) == ["exif:GPSLatitude", "dc:title", "date:create"]
        )
        let placed = try Self.rewrite(png) { $0.location = PhotoLocation(latitude: 1, longitude: 2) }
        #expect(
            Set(placed.texts.values.map(\.keyword)) == [
                "exif:DateTimeOriginal",
                "dc:title",
                "date:create"
            ]
        )
    }

    /// Of several creators in a PNG's XMP, ImageIO reads only the first unless EXIF names them too.
    @Test(
        "Several creators go into EXIF as well, which a file with none gets for them; one does not"
    )
    func creators() throws {
        let several = try Self.rewrite(Writer.PNG()) { $0.creators = ["Ann Smith", "Bob Jones"] }
        let block = try EXIFBlock(try #require(several.exif?.bytes))
        #expect(block.text(Tag.artist, in: .primary) == "Ann Smith; Bob Jones")
        #expect(
            try XMPPacket(try #require(several.copies.xmp)).list(.creator) == [
                "Ann Smith",
                "Bob Jones"
            ]
        )
        let one = try Self.rewrite(Writer.PNG()) { $0.creators = ["Ann Smith"] }
        #expect(one.exif == nil)
    }
}

/// What is refused, and what reading back notices.
extension PhotoPNGWriteTests {
    @Test("A layout an edit could not be read back from is refused before anything is written", arguments: [
        "EXIF twice", "XMP twice", "EXIF after the picture", "XMP after the picture",
        "EXIF and a profile",
        "IPTC in a profile", "Photoshop's in a profile", "XMP in a plain text",
        "a profile that does not read"
    ])
    func refused(_ layout: String) throws {
        let exif = PNGMetadataFile.chunk("eXIf", Writer.cameraTIFF().bytes())
        let xmp = Writer.xmpChunk(Writer.packet(""))
        let png = switch layout {
        case "EXIF twice": Writer.PNG(head: [exif, exif])
        case "XMP twice": Writer.PNG(head: [xmp, xmp])
        case "EXIF after the picture": Writer.PNG(tail: [exif])
        case "XMP after the picture": Writer.PNG(tail: [xmp])
        case "EXIF and a profile":
            Writer.PNG(head: [exif, Writer.rawProfile("exif", Writer.cameraTIFF().bytes())])
        case "IPTC in a profile":
            Writer.PNG(head: [Writer.rawProfile("iptc", Writer.records([(5, "Old")]))])
        case "Photoshop's in a profile":
            Writer.PNG(head: [Writer.rawProfile("8bim", Writer.records([(5, "Old")]))])
        case "XMP in a plain text":
            Writer.PNG(head: [Writer.text(PNGMetadataFile.xmpKeyword, Writer.packet(""))])
        default: Writer.PNG(head: [Writer.text("Raw profile type exif", "\nexif\n      99\n4d4d\n")])
        }
        #expect(throws: PhotoEditRefusal.unsupportedLayout) {
            try PhotoMetadataWrite.rewrite(
                png.bytes(), edited: PhotoMetadata(title: "New"), original: PhotoDetails()
            )
        }
    }

    @Test(
        "A PNG is told by its signature and first chunk: an app's own, with CgBI first, is not edited"
    )
    func recognized() throws {
        let png = Writer.PNG().bytes()
        #expect(PhotoMetadataWrite.format(of: png) == .png)
        let crushed = PNGMetadataFile.signature + PNGMetadataFile.chunk("CgBI", [0x50, 0, 0x20, 6])
            + png.dropFirst(8)
        #expect(PhotoMetadataWrite.format(of: crushed) == nil)
        #expect(throws: PNGMetadataFile.Failure.notPNG) { try PNGMetadataFile(crushed) }
        #expect(throws: PNGMetadataFile.Failure.damaged) { try PNGMetadataFile(
            Array(png.dropLast(20))
        ) }
        #expect(throws: PhotoEditRefusal.unsupportedFormat) {
            try PhotoMetadataWrite.rewrite(
                Array(png.dropLast(20)), edited: PhotoMetadata(title: "New"),
                original: PhotoDetails()
            )
        }
    }

    @Test("Reading back notices a byte of the picture, of another chunk or of the new copy changed")
    func noticesOtherChanges() throws {
        let png = Writer.PNG(head: [PNGMetadataFile.chunk("gAMA", [0, 0, 0xB1, 0x8F])])
        let original = png.bytes()
        let rewritten = try PhotoFileWriteTests.rewrite(original, from: PhotoDetails()) { $0.title = "New" }
        let file = try PNGMetadataFile(rewritten.bytes)
        let old = try PNGMetadataFile(original)
        #expect(PNGMetadataWrite.keepsEverythingElse(file, original: old))
        for type in ["gAMA", "IDAT", "iTXt"] {
            let chunk = try #require(file.chunks.first { $0.type == type })
            var bytes = rewritten.bytes
            bytes[chunk.dataRange.lowerBound + 3] ^= 1
            #expect(
                !PhotoMetadataWrite.holdsOnlyTheEdit(bytes, original: original, rewritten: rewritten),
                "\(type) on disk"
            )
            guard type != "iTXt" else { continue }
            #expect(
                !PNGMetadataWrite.keepsEverythingElse(try PNGMetadataFile(bytes), original: old),
                "\(type)"
            )
        }
    }

    @Test("A creation time in the words PNG asks for, its weekday right across a leap year and a century", arguments: [
        ("2000-02-29", "Tue, 29 Feb 2000"), ("2000-03-01", "Wed, 01 Mar 2000"),
        ("1900-01-01", "Mon, 01 Jan 1900"), ("2026-12-19", "Sat, 19 Dec 2026")
    ])
    func creationTime(_ day: String, _ text: String) throws {
        let date = try #require(PhotoMetadataEdit.xmpDate("\(day)T23:05:09"))
        #expect(PNGMetadataWrite.creationTime(date) == "\(text) 23:05:09", "no offset is made up")
    }
}
