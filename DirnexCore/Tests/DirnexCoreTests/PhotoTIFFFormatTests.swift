import Foundation
import Testing

@testable import DirnexCore

/// Which files an edit of a TIFF's metadata is for, and which that are TIFFs in shape are left alone
/// (PLAN.md §M46 ▸ Slice 11): a camera's RAW above all.
@Suite("Photo TIFF format")
struct PhotoTIFFFormatTests {
    private typealias Writer = PhotoTestWriter

    @Test("A camera's RAW, which is a TIFF in shape, is refused by what its directories hold", arguments: [
        "a colour filter array", "linear sensor data", "a DNG's version", "a filter's pattern",
        "Canon's mark"
    ])
    func raw(_ mark: String) throws {
        var page = Writer.Page()
        switch mark {
        case "a colour filter array": page.under = [(0x0106, .short(32803)), (0x0103, .short(1))]
        case "linear sensor data": page.under = [(0x0106, .short(34892)), (0x0103, .short(1))]
        case "a DNG's version": page.primary = [(0xC612, .bytes([1, 4, 0, 0]))]
        case "a filter's pattern": page.under = [(0x828E, .bytes([0, 1, 1, 2]))]
        default: page.strip = Array("CR".utf8) + [2, 0] + Array(repeating: 0, count: 20)
        }
        let bytes = Writer.tiffFile([page], order: .littleEndian)
        #expect(throws: TIFFMetadataFile.Failure.raw) { try TIFFMetadataFile(bytes) }
        #expect(throws: PhotoEditRefusal.unsupportedFormat) {
            try PhotoMetadataWrite.rewrite(
                bytes, edited: PhotoMetadata(title: "New"), original: PhotoDetails()
            )
        }
        // The same page without the mark is edited.
        #expect(throws: Never.self) { try TIFFMetadataFile(Writer.tiffFile([Writer.Page()])) }
    }

    @Test("A BigTIFF, a chain of pages that comes round, and pages ImageIO did not read are refused")
    func refused() throws {
        var big = Writer.tiffFile([Writer.Page()], order: .littleEndian)
        big[2] = 43
        #expect(PhotoMetadataWrite.format(of: big) == nil)

        var loop = Writer.tiffFile([Writer.Page(), Writer.Page()])
        let file = try TIFFMetadataFile(loop)
        let last = try #require(file.directories.tables.last)
        let nextAt = last.offset + 2 + 12 * last.entries.count
        loop.replaceSubrange(
            nextAt..<(nextAt + 4),
            with: EXIFBlock.bytes(of: UInt32(file.pages[0]), .bigEndian)
        )
        #expect(throws: TIFFMetadataFile.Failure.damaged) { try TIFFMetadataFile(loop) }

        #expect(throws: PhotoEditRefusal.unsupportedLayout) {
            try PhotoMetadataWrite.rewrite(
                Writer.tiffFile([Writer.Page(), Writer.Page()]),
                edited: PhotoMetadata(title: "New"),
                original: PhotoDetails()
            )
        }
    }

    @Test(
        "The file to edit is told by its directories and its name, and the app's answer is still JPEG and HEIC"
    )
    func editableFormat() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        func write(_ name: String, _ bytes: [UInt8]) throws -> String {
            let path = tree.path(name)
            try Data(bytes).write(to: URL(fileURLWithPath: path))
            return path
        }
        let tiff = Writer.tiffFile([Writer.Page()], order: .littleEndian)
        let raw = Writer.tiffFile(
            [Writer.Page(under: [(0x0106, .short(32803))])], order: .littleEndian
        )
        let expected: KeyValuePairs<String, ([UInt8], PhotoFormat?)> = [
            "scan.tif": (tiff, .tiff), "scan.TIFF": (tiff, .tiff), "photo.nef": (tiff, nil),
            "raw.tif": (raw, nil), "cut.tif": (Array(tiff.prefix(40)), nil),
            "shot.png": (Writer.PNG().bytes(), .png), "notes.txt": (Array("II".utf8), nil),
            "photo.jpg": (Writer.JPEG(segments: [Writer.app0()]).bytes(), .jpeg),
            "photo.heic": (Writer.HEIF().bytes(), .heif)
        ]
        for (name, (bytes, format)) in expected {
            let path = try write(name, bytes)
            #expect(PhotoMetadataSave.editableFormat(fileAt: path) == format, "\(name)")
            #expect(
                PhotoMetadataSave.canEdit(fileAt: path) == (format == .jpeg || format == .heif),
                "\(name)"
            )
        }
        #expect(PhotoMetadataSave.editableFormat(fileAt: tree.path("none.tif")) == nil)
    }
}
