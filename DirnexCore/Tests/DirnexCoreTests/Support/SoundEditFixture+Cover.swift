import Foundation
import Testing

@testable import DirnexCore

/// Pictures for a song's cover (PLAN.md §M46 ▸ Slice 10): the two the fixtures carry, which FFmpeg and
/// LAME's tagger wrote, and headers minted by hand for the shapes they lack. A cover's places in a FLAC
/// block, an ID3 frame and an MP4 `data` box are minted here too, by the specifications rather than by
/// the writer under test.
extension SoundEditFixture {
    /// The bytes of the first picture in the fixture `name`.
    static func picture(in name: String) throws -> Data {
        let data = try bytes(name)
        let picture = try #require(try tags(data).pictures.first)
        return try picture.data(from: DataByteSource(data))
    }

    /// The 16×16 RGB PNG FFmpeg put in `lavf-tagged.flac` and `lavf-tagged.m4a`.
    static func png() throws -> SoundCover {
        try #require(SoundCover(data: picture(in: "lavf-tagged.flac")))
    }

    /// The 16×16 baseline JPEG in `lame-vbr.mp3`, its Huffman tables before its frame header.
    static func jpeg() throws -> SoundCover {
        try #require(SoundCover(data: picture(in: "lame-vbr.mp3")))
    }

    // MARK: - Headers

    /// A JPEG's markers up to its scan: `before` after the start, then a frame header of type `frame`, then
    /// a scan of a few bytes and the end.
    static func mintedJPEG(
        width: Int,
        height: Int,
        components: UInt8 = 3,
        precision: UInt8 = 8,
        frame: UInt8 = 0xC0,
        before: [UInt8] = []
    ) -> Data {
        var bytes: [UInt8] = [0xFF, 0xD8] + before
        bytes += [0xFF, frame] + MP4TestWriter.be16(8 + 3 * Int(components)) + [precision]
        bytes += MP4TestWriter.be16(height) + MP4TestWriter.be16(width) + [components]
        for component in 0..<components { bytes += [component + 1, 0x11, 0] }
        bytes += [0xFF, 0xDA, 0, 8, 1, 1, 0, 0, 63, 0, 0x12, 0x34, 0x56, 0xFF, 0xD9]
        return Data(bytes)
    }

    /// A PNG of one row: `IHDR`, a palette of `palette` colours where given, a few bytes of pixels, the end.
    /// The checksums are zero, which nothing here reads.
    static func mintedPNG(
        width: Int,
        height: Int,
        bitDepth: UInt8 = 8,
        colorType: UInt8,
        palette: Int? = nil
    ) -> Data {
        func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
            MP4TestWriter.be32(body.count) + Array(type.utf8) + body + [0, 0, 0, 0]
        }
        var bytes: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        bytes += chunk(
            "IHDR",
            MP4TestWriter.be32(width) + MP4TestWriter.be32(height) + [bitDepth, colorType, 0, 0, 0]
        )
        if let palette { bytes += chunk("PLTE", [UInt8](repeating: 0x80, count: 3 * palette)) }
        bytes += chunk("IDAT", [0x78, 0x9C, 0x63, 0x00, 0x00, 0x00, 0x01, 0x00, 0x01])
        bytes += chunk("IEND", [])
        return Data(bytes)
    }

    // MARK: - Where a cover goes

    /// A FLAC `PICTURE` block's body, as the format's specification lays it out.
    static func flacPicture(
        type: Int,
        mime: String,
        description: String = "",
        width: Int,
        height: Int,
        depth: Int = 24,
        colors: Int = 0,
        _ data: Data
    ) -> [UInt8] {
        var body = MP4TestWriter.be32(type) + MP4TestWriter.be32(mime.utf8.count) + Array(mime.utf8)
        body += MP4TestWriter.be32(description.utf8.count) + Array(description.utf8)
        body += MP4TestWriter.be32(width) + MP4TestWriter.be32(height)
        body += MP4TestWriter.be32(depth) + MP4TestWriter.be32(colors)
        return body + MP4TestWriter.be32(data.count) + [UInt8](data)
    }

    /// An `APIC` frame's body: Latin-1, the MIME type, the picture's type, an empty description, the bytes.
    static func apic(type: UInt8, mime: String, _ data: Data) -> [UInt8] {
        [0] + Array(mime.utf8) + [0, type, 0] + [UInt8](data)
    }

    /// An MP4 `data` box holding a picture of data type `type`.
    static func mp4Picture(type: UInt8, _ data: Data) -> [UInt8] {
        MP4TestWriter.box("data", [0, 0, 0, type, 0, 0, 0, 0], [UInt8](data))
    }

    /// The `data` boxes of the M4A's first `covr` item, each whole.
    static func coverBoxes(_ data: Data) throws -> [Data] {
        let item = try box(["moov", "udta", "meta", "ilst", "covr"], in: data)
        return boxes(data, item.start + 8..<item.end).map { data[$0.start..<$0.end] }
    }

    /// The pictures' bytes in `data`, in the reader's order.
    static func pictures(_ data: Data) throws -> [Data] {
        try tags(data).pictures.map { try $0.data(from: DataByteSource(data)) }
    }
}
