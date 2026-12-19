import Foundation
import Testing

@testable import DirnexCore

/// EXIF's TIFF block read and edited without moving a byte the edit leaves alone (PLAN.md §M46 ▸
/// Slice 5): a maker note counts its offsets from the block's start, so it is found where it was or not
/// at all.
@Suite("EXIF block editor")
struct EXIFBlockEditorTests {
    private typealias Writer = PhotoTestWriter
    private typealias Tag = PhotoEXIFEdit.Tag

    private static func block(_ order: EXIFBlock.ByteOrder = .bigEndian, gps: Bool = true) throws -> EXIFBlock {
        try EXIFBlock(Writer.cameraTIFF(order: order, gps: gps).bytes())
    }

    /// Every entry of `kind` but `except` holds the bytes it held, where it held them.
    private static func kept(
        _ new: EXIFBlock,
        _ old: EXIFBlock,
        _ kind: EXIFBlock.DirectoryKind,
        except: Set<UInt16> = []
    ) -> Bool {
        guard let directory = old.directories[kind] else { return true }
        return directory.entries.filter { !except.contains($0.tag) }.allSatisfy { entry in
            guard let range = old.valueRange(of: entry) else { return true }
            let moved = new.entry(entry.tag, in: kind)
            return moved?.field == entry.field && new.bytes.count >= range.upperBound
                && new.bytes[range] == old.bytes[range]
        }
    }

    @Test("A camera's block reads in both byte orders: every directory, the texts and the rationals", arguments: [
        EXIFBlock.ByteOrder.bigEndian, .littleEndian
    ])
    func reads(_ order: EXIFBlock.ByteOrder) throws {
        let block = try Self.block(order)
        #expect(block.order == order)
        #expect(Set(block.directories.keys) == Set(EXIFBlock.DirectoryKind.allCases))
        #expect(block.text(0x0110, in: .primary) == "Camera One")
        #expect(block.integer(Tag.orientation, in: .primary) == 6)
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2020:01:02 03:04:05")
        #expect(block.rationals(0x0002, in: .gps) == [51, 30, 0])
        #expect(block.text(0x0001, in: .interoperability) == "R98")
        let note = try #require(block.entry(0x927C, in: .exif))
        #expect(block.value(of: note) == Writer.makerNote)
    }

    @Test("A block that is not TIFF, or whose directory runs past its end, does not read")
    func damaged() throws {
        #expect(throws: EXIFBlock.Failure.notTIFF) { try EXIFBlock(Array("not a tiff".utf8)) }
        var bytes = Writer.cameraTIFF().bytes()
        // IFD0's entry count, made far larger than the block.
        bytes[8] = 0x7F
        #expect(throws: EXIFBlock.Failure.self) { try EXIFBlock(bytes) }
    }

    @Test(
        "A date set: written in the old value's place, every other byte where it was, the maker note too"
    )
    func dateInPlace() throws {
        let old = try Self.block()
        var editor = EXIFBlockEditor(old)
        editor.set(.text("2024:05:06 07:08:09"), tag: Tag.dateTimeOriginal, in: .exif)
        let new = try EXIFBlock(editor.build())
        #expect(new.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(new.bytes.count == old.bytes.count, "the same length fits where the old one was")
        for kind in EXIFBlock.DirectoryKind.allCases {
            #expect(Self.kept(new, old, kind, except: [Tag.dateTimeOriginal]), "\(kind)")
        }
        let thumbnail = try #require(old.entry(0x0201, in: .thumbnail))
        #expect(new.entry(0x0201, in: .thumbnail) == thumbnail)
    }

    @Test("An offset added: the EXIF directory grows, so it is written again after the block's end")
    func directoryGrows() throws {
        let old = try Self.block(.littleEndian)
        var editor = EXIFBlockEditor(old)
        editor.set(.text("+02:00"), tag: Tag.offsetTimeOriginal, in: .exif)
        let new = try EXIFBlock(editor.build())
        #expect(new.text(Tag.offsetTimeOriginal, in: .exif) == "+02:00")
        #expect(new.text(Tag.dateTimeOriginal, in: .exif) == "2020:01:02 03:04:05")
        #expect(new.bytes.starts(with: old.bytes.prefix(8)))
        let oldDirectory = try #require(old.directories[.exif])
        let newDirectory = try #require(new.directories[.exif])
        #expect(newDirectory.offset >= old.bytes.count, "moved past the end")
        // The old table is gone, its room taken by the new value, so the block grows by the table alone;
        // every value the table pointed to stays.
        #expect(new.bytes[oldDirectory.tableRange] != old.bytes[oldDirectory.tableRange])
        #expect(new.bytes.count <= old.bytes.count + 1 + 6 + 12 * newDirectory.entries.count)
        for kind in EXIFBlock.DirectoryKind.allCases {
            #expect(Self.kept(new, old, kind), "\(kind)")
        }
        #expect(new.directories[.interoperability] == old.directories[.interoperability])
    }

    @Test(
        "A place replaced: the old record's bytes are cleared, the new one reads, the pointer follows"
    )
    func placeReplaced() throws {
        let old = try Self.block()
        var editor = EXIFBlockEditor(old)
        try editor.replace(.gps, with: [
            0x0001: .text("S"), 0x0002: .rationals([(33, 1), (51, 1), (5_400, 100)], .bigEndian)
        ])
        let new = try EXIFBlock(editor.build())
        #expect(new.text(0x0001, in: .gps) == "S")
        #expect(new.rationals(0x0002, in: .gps) == [33, 51, 54])
        #expect(new.entry(0x001D, in: .gps) == nil, "the old record's date stamp goes with it")
        for kind in [EXIFBlock.DirectoryKind.exif, .interoperability, .thumbnail] {
            #expect(Self.kept(new, old, kind), "\(kind)")
        }
        // The old record's date stamp is in the block nowhere else; it is cleared, not left behind.
        #expect(old.bytes.firstRange(of: Array("2020:01:02\0".utf8)) != nil)
        #expect(new.bytes.firstRange(of: Array("2020:01:02\0".utf8)) == nil)
    }

    @Test("A place removed: the pointer goes, and every byte of the record is zero")
    func placeRemoved() throws {
        let old = try Self.block()
        var editor = EXIFBlockEditor(old)
        try editor.remove(.gps)
        let new = try EXIFBlock(editor.build())
        #expect(new.directories[.gps] == nil)
        #expect(new.entry(EXIFBlock.PointerTag.gps, in: .primary) == nil)
        let oldGPS = try #require(old.directories[.gps])
        #expect(new.bytes[oldGPS.tableRange].allSatisfy { $0 == 0 })
        let latitude = try #require(old.entry(0x0002, in: .gps))
        let range = try #require(old.valueRange(of: latitude))
        #expect(new.bytes[range].allSatisfy { $0 == 0 })
        #expect(Self.kept(new, old, .exif))
        #expect(Self.kept(new, old, .thumbnail))
    }

    @Test("Only the GPS directory may be replaced or removed")
    func onlyGPS() throws {
        var editor = EXIFBlockEditor(try Self.block())
        #expect(throws: EXIFBlockEditor.Failure.unsupportedDirectory) { try editor.remove(.exif) }
        #expect(throws: EXIFBlockEditor.Failure.unsupportedDirectory) { try editor.replace(
            .primary,
            with: [:]
        ) }
    }

    @Test("A new block for a file with none: a date and an EXIF directory made for it")
    func empty() throws {
        var editor = EXIFBlockEditor.empty()
        editor.set(.short(8, .bigEndian), tag: Tag.orientation, in: .primary)
        editor.set(.text("2024:05:06 07:08:09"), tag: Tag.dateTimeOriginal, in: .exif)
        let block = try EXIFBlock(editor.build())
        #expect(block.integer(Tag.orientation, in: .primary) == 8)
        #expect(block.text(Tag.dateTimeOriginal, in: .exif) == "2024:05:06 07:08:09")
        #expect(block.entry(EXIFBlock.PointerTag.exif, in: .primary) != nil)
    }

    @Test("An edit that changes nothing gives back the block's own bytes")
    func unchanged() throws {
        let old = try Self.block()
        #expect(EXIFBlockEditor(old).build() == old.bytes)
    }

    @Test("A last directory written without its next pointer, right at the block's end, is edited")
    func noNextPointer() throws {
        // IFD0 with a caption of three letters, and nothing after it.
        let bytes: [UInt8] = [
            0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x0E, 0, 2, 0, 0, 0, 4, 0x61, 0x62, 0x63, 0
        ]
        let old = try EXIFBlock(bytes)
        #expect(old.text(Tag.imageDescription, in: .primary) == "abc")
        var editor = EXIFBlockEditor(old)
        editor.set(.text("A longer caption"), tag: Tag.imageDescription, in: .primary)
        let new = try EXIFBlock(editor.build())
        #expect(new.text(Tag.imageDescription, in: .primary) == "A longer caption")
    }

    @Test("A TIFF's page is read as a block of its own, the page after it not taken for a thumbnail")
    func page() throws {
        let file = Writer.tiffFile([
            Writer.Page(primary: [(Tag.artist, .ascii("First"))]),
            Writer.Page(primary: [(Tag.artist, .ascii("Second"))])
        ])
        let pages = try TIFFMetadataFile(file).pages
        let blocks = try pages.map { try EXIFBlock(page: $0, of: file) }
        #expect(blocks.map { $0.text(Tag.artist, in: .primary) } == ["First", "Second"])
        #expect(blocks.allSatisfy { $0.directories[.thumbnail] == nil })
        #expect(throws: EXIFBlock.Failure.damagedDirectory) { try EXIFBlock(
            page: file.count,
            of: file
        ) }
    }
}
