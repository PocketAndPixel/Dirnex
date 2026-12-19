import Foundation
import Testing

@testable import DirnexCore

/// A TIFF's new metadata written into every page of it, with no strip or other value moved (PLAN.md §M46
/// ▸ Slice 11; Oleg, 2026-12-19).
@Suite("Photo TIFF write")
struct PhotoTIFFWriteTests {
    private typealias Writer = PhotoTestWriter
    private typealias Tag = PhotoEXIFEdit.Tag
    private typealias FileTag = TIFFMetadataFile.Tag

    private static let newDate = PhotoDate(
        year: 2024, month: 5, day: 6, hour: 7, minute: 8, second: 9, utcOffset: 7200
    )
    private static let place = PhotoLocation(latitude: 48.85837, longitude: 2.294481)

    /// What ImageIO would read of a file whose pages say nothing, for `count` pages.
    private static func details(pages count: Int) -> PhotoDetails {
        var details = PhotoDetails()
        details.laterPages = Array(repeating: PhotoDetails(), count: count - 1)
        return details
    }

    /// A page as a camera's EXIF has it, with its own strip.
    private static func cameraPage(_ order: EXIFBlock.ByteOrder, fill: UInt8 = 0x5A) -> Writer.Page {
        let camera = Writer.cameraTIFF(order: order)
        return Writer.Page(
            primary: camera.primary, exif: camera.exif, gps: camera.gps,
            strip: Array(repeating: fill, count: 25)
        )
    }

    /// The rewritten file's pages, checked as a save checks them: nothing but the edit differs.
    private static func rewrite(
        _ bytes: [UInt8],
        from original: PhotoDetails,
        _ change: (inout PhotoMetadata) -> Void
    ) throws -> [EXIFBlock] {
        let rewritten = try PhotoFileWriteTests.rewrite(bytes, from: original, change)
        #expect(rewritten.format == .tiff)
        #expect(
            PhotoMetadataWrite.holdsOnlyTheEdit(
                rewritten.bytes,
                original: bytes,
                rewritten: rewritten
            )
        )
        let file = try TIFFMetadataFile(rewritten.bytes)
        let old = try TIFFMetadataFile(bytes)
        #expect(file.pictureRanges == old.pictureRanges)
        for range in old.pictureRanges {
            #expect(file.bytes[range] == old.bytes[range])
        }
        return try file.pages.map { try EXIFBlock(page: $0, of: file.bytes) }
    }

    private static func packet(_ page: EXIFBlock) throws -> XMPPacket {
        let entry = try #require(page.entry(FileTag.xmp, in: .primary))
        return try XMPPacket(Data(page.value(of: entry)))
    }

    @Test("The words, the date and the place land in the page, and no strip or maker note moves", arguments: [
        EXIFBlock.ByteOrder.bigEndian, .littleEndian
    ])
    func page(_ order: EXIFBlock.ByteOrder) throws {
        let bytes = Writer.tiffFile([Self.cameraPage(order)], order: order)
        let pages = try Self.rewrite(bytes, from: PhotoFileWriteTests.cameraDetails()) {
            $0.title = "New title"
            $0.caption = "A new caption, longer than the one that was there"
            $0.dateTaken = Self.newDate
            $0.location = Self.place
        }
        let page = try #require(pages.first)
        #expect(page.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(page.text(Tag.offsetTimeOriginal, in: .exif) == "+02:00")
        #expect(page.rationals(0x0002, in: .gps).first == 48)
        #expect(
            page.text(Tag.imageDescription, in: .primary)
                == "A new caption, longer than the one that was there"
        )
        #expect(try Self.packet(page).text(.title) == "New title")
        #expect(page.entry(FileTag.xmp, in: .primary)?.type == 1)
        let old = try EXIFBlock(page: try TIFFMetadataFile(bytes).pages[0], of: bytes)
        #expect(
            page.entry(0x927C, in: .exif) == old.entry(0x927C, in: .exif),
            "the maker note's place"
        )
        #expect(page.text(0x0110, in: .primary) == "Camera One")
    }

    @Test(
        "Every page gets the edit, each is found from the one before, and its own other words stay"
    )
    func everyPage() throws {
        let order = EXIFBlock.ByteOrder.littleEndian
        let bytes = Writer.tiffFile([
            Writer.Page(strip: Array(repeating: 1, count: 30)),
            Writer.Page(
                primary: [
                    (Tag.imageDescription, .ascii("page two")),
                    (Tag.copyright, .ascii("Someone"))
                ],
                strip: Array(repeating: 2, count: 30)
            ),
            Writer.Page(
                primary: [
                    (
                        FileTag.xmp,
                        .undefined(Array(Writer.packet("<vendor:Thing>3</vendor:Thing>").utf8))
                    )
                ],
                strip: Array(repeating: 3, count: 30)
            )
        ], order: order)
        let pages = try Self.rewrite(bytes, from: Self.details(pages: 3)) {
            $0.caption = "One caption for every page"
            $0.dateTaken = Self.newDate
        }
        #expect(pages.count == 3)
        for page in pages {
            #expect(page.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
            #expect(try Self.packet(page).text(.description) == "One caption for every page")
        }
        #expect(
            pages[0].text(Tag.imageDescription, in: .primary) == nil,
            "EXIF's words only where it had them"
        )
        #expect(pages[1].text(Tag.imageDescription, in: .primary) == "One caption for every page")
        #expect(pages[1].text(Tag.copyright, in: .primary) == "Someone")
        #expect(pages[2].entry(FileTag.xmp, in: .primary)?.type == 7, "the type the page had it in")
    }

    @Test("A page nothing changes in still names the next one where it went")
    func unchangedBefore() throws {
        var bytes = Writer.tiffFile([
            Writer.Page(primary: [(Tag.copyright, .ascii("First"))]), Writer.Page(),
            Writer.Page(primary: [(Tag.copyright, .ascii("Abc"))])
        ])
        // The last page's strip is told to lie over its directory, whose bytes then cannot be written over,
        // so the directory goes to the file's end.
        let last = try #require(try TIFFMetadataFile(bytes).directories.tables.last)
        let strip = try #require(last.entries.firstIndex { $0.tag == 0x0111 })
        let stripAt = last.offset + 2 + 12 * strip + 8
        bytes.replaceSubrange(
            stripAt..<(stripAt + 4), with: EXIFBlock.bytes(of: UInt32(last.offset), .bigEndian)
        )
        var original = Self.details(pages: 3)
        original.copyright = "First"
        original.laterPages[1].copyright = "Abc"
        let pages = try Self.rewrite(bytes, from: original) { $0.copyright = nil }
        #expect(pages.map { $0.text(Tag.copyright, in: .primary) } == [nil, nil, nil])
        let old = try TIFFMetadataFile(bytes).pages
        let new = pages.compactMap { $0.directories[.primary]?.offset }
        #expect(new[..<2] == old[..<2], "the two before it stay")
        #expect(new[2] >= bytes.count)
    }

    @Test(
        "A place two pages shared is cleared from the file once both have the new one, and left for one"
    )
    func shared() throws {
        let camera = Writer.cameraTIFF()
        let bytes = Writer.tiffFile([
            Writer.Page(gps: camera.gps), Writer.Page(sharesFirstGPS: true)
        ])
        let old = try EXIFBlock(page: try TIFFMetadataFile(bytes).pages[0], of: bytes)
        let gps = try #require(old.directories[.gps])
        var original = Self.details(pages: 2)
        original.location = PhotoLocation(latitude: 51.5, longitude: -0.1275)
        original.laterPages[0].location = original.location
        let pages = try Self.rewrite(bytes, from: original) { $0.location = nil }
        #expect(pages.allSatisfy { $0.directories[.gps] == nil })
        let after = pages[0].bytes
        #expect(after[gps.tableRange].allSatisfy { $0 == 0 })
        for entry in gps.entries {
            guard let range = old.valueRange(of: entry) else { continue }
            #expect(after[range].allSatisfy { $0 == 0 }, "the old place's value")
        }
        // An edit that leaves the place alone leaves what they share alone.
        let kept = try Self.rewrite(bytes, from: original) { $0.title = "New" }
        #expect(kept.allSatisfy { $0.rationals(0x0002, in: .gps) == [51, 30, 0] })
    }

    // MARK: - IPTC

    @Test("IPTC keeps the type it had, LONGs filled up with zeros, and its digest goes on matching", arguments: [
        UInt16(7), 1, 4
    ])
    func iptc(type: UInt16) throws {
        // 33 bytes, so that LONGs need three more.
        let records = Writer.records([(5, "Old title"), (120, "Words!!")])
        let padded = records + Array(repeating: 0, count: (4 - records.count % 4) % 4)
        let value: Writer.Value = switch type {
        case 4: .longs(padded)
        case 1: .bytes(records)
        default: .undefined(records)
        }
        let bytes = Writer.tiffFile([Writer.Page(primary: [
            (FileTag.iptc, value), (FileTag.photoshop, Writer.photoshopValue(records))
        ])], order: .littleEndian)
        var original = PhotoDetails()
        original.title = "Old title"
        original.caption = "Words!!"
        let page = try #require(
            try Self.rewrite(bytes, from: original) { $0.title = "A new title" }.first
        )
        let entry = try #require(page.entry(FileTag.iptc, in: .primary))
        #expect(entry.type == type)
        let new = try IPTCRecords(page.value(of: entry))
        #expect(new.texts(IPTCRecords.Number.title) == ["A new title"])
        #expect(new.texts(IPTCRecords.Number.caption) == ["Words!!"])
        let resources = try #require(try Self.resources(page))
        #expect(
            resources.data(PhotoshopResources.ResourceID.iptcDigest) == IPTCRecords.digest(new.bytes)
        )
        #expect(
            resources.data(PhotoshopResources.ResourceID.iptc) == new.bytes,
            "Photoshop's copy too"
        )
        #expect(resources.data(0x03ED) == Array(repeating: 0x11, count: 16))
    }

    @Test(
        "A digest that did not match still does not, and records only Photoshop's resources hold are edited"
    )
    func photoshopOnly() throws {
        let records = Writer.records([(5, "Old title")])
        let stale = [UInt8](repeating: 7, count: 16)
        let bytes = Writer.tiffFile([
            Writer.Page(
                primary: [(FileTag.photoshop, Writer.photoshopValue(records, digest: stale))]
            ),
            Writer.Page(primary: [(FileTag.photoshop, Writer.photoshopValue(records))])
        ])
        let pages = try Self.rewrite(bytes, from: Self.details(pages: 2)) { $0.title = "A new title" }
        let digest = PhotoshopResources.ResourceID.iptcDigest
        for page in pages {
            let resources = try #require(try Self.resources(page))
            let new = try #require(resources.data(PhotoshopResources.ResourceID.iptc))
            #expect(try IPTCRecords(new).texts(IPTCRecords.Number.title) == ["A new title"])
            #expect(
                page.entry(FileTag.iptc, in: .primary) == nil,
                "none is made for a page without it"
            )
        }
        #expect(try Self.resources(pages[0])?.data(digest) == stale)
        let second = try #require(try Self.resources(pages[1]))
        #expect(
            second.data(digest) == second.data(PhotoshopResources.ResourceID.iptc).map(
                IPTCRecords.digest
            )
        )
    }

    private static func resources(_ page: EXIFBlock) throws -> PhotoshopResources? {
        let entry = try #require(page.entry(FileTag.photoshop, in: .primary))
        return PhotoshopResources(payload: PhotoshopResources.header + page.value(of: entry))
    }
}

extension PhotoTIFFWriteTests {
    @Test("Reading back notices a strip, a kept value or a page's other entry changed")
    func noticesOtherChanges() throws {
        let bytes = Writer.tiffFile(
            [Self.cameraPage(.bigEndian), Self.cameraPage(.bigEndian, fill: 9)]
        )
        var original = PhotoFileWriteTests.cameraDetails()
        original.laterPages = [PhotoFileWriteTests.cameraDetails()]
        let rewritten = try PhotoFileWriteTests.rewrite(bytes, from: original) { $0.title = "New" }
        let old = try TIFFMetadataFile(bytes)
        let file = try TIFFMetadataFile(rewritten.bytes)
        #expect(TIFFMetadataWrite.keepsEverythingElse(file, original: old))
        let second = try EXIFBlock(page: file.pages[1], of: file.bytes)
        let model = try #require(second.entry(0x0110, in: .primary))
        let note = try #require(second.entry(0x927C, in: .exif))
        let changed = [
            "the second strip": file.pictureRanges[1].lowerBound,
            "its model": try #require(second.valueRange(of: model)).lowerBound,
            "its maker note": try #require(second.valueRange(of: note)).lowerBound,
            "its first entry's count": file.pages[1] + 2 + 7
        ]
        for (what, offset) in changed {
            var damaged = rewritten.bytes
            damaged[offset] ^= 1
            #expect(
                !PhotoMetadataWrite.holdsOnlyTheEdit(damaged, original: bytes, rewritten: rewritten),
                "\(what) on disk"
            )
            let file = try TIFFMetadataFile(damaged)
            #expect(!TIFFMetadataWrite.keepsEverythingElse(file, original: old), "\(what)")
        }
    }
}
