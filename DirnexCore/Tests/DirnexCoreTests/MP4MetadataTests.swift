import Foundation
import Testing

@testable import DirnexCore

/// An MP4's or a MOV's tags in each of their three forms (PLAN.md §M46 ▸ Slice 2), minted: iTunes' items
/// with the binary ones FFmpeg writes as text, QuickTime's keyed items as an iPhone writes them, and
/// QuickTime's old text atoms.
@Suite("MP4 metadata")
struct MP4MetadataTests {
    typealias Writer = MP4TestWriter

    /// A box whose type is given as bytes: `©nam`'s first is 0xA9, and a keyed item's type is a number.
    static func box(_ type: [UInt8], _ body: [UInt8]) -> [UInt8] {
        Writer.be32(body.count + 8) + type + body
    }

    static func copyright(_ name: String) -> [UInt8] {
        [0xA9] + Array(name.utf8)
    }

    /// A `data` box of `type` holding `value`, after its locale.
    static func data(_ type: Int, _ value: [UInt8]) -> [UInt8] {
        Writer.box("data", Writer.be32(type), Writer.be32(0), value)
    }

    static func text(_ value: String) -> [UInt8] {
        data(1, Array(value.utf8))
    }

    /// ISO's `meta`, with its version and flags, holding a handler of `kind` and `contents`.
    static func meta(kind: String, fullBox: Bool = true, _ contents: [UInt8]) -> [UInt8] {
        let handler = Writer.box("hdlr", [0, 0, 0, 0, 0, 0, 0, 0], Array(kind.utf8), Array(
            "appl".utf8
        ), [UInt8](
            repeating: 0,
            count: 9
        ))
        return Writer.box("meta", fullBox ? [0, 0, 0, 0] : [], handler, contents)
    }

    static func file(_ movie: [UInt8]) throws -> MP4File {
        try MP4File(
            source: DataByteSource(
                Data(Writer.box("ftyp", Array("M4A ".utf8), [0, 0, 0, 0]) + movie)
            )
        )
    }

    @Test(
        "iTunes' items: text, trkn and disk in binary, gnre's number, tmpo, a freeform item, ©enc and covr"
    )
    func itunes() throws {
        let freeform = Writer.box(
            "----",
            Writer.box("mean", [0, 0, 0, 0], Array("com.apple.iTunes".utf8)),
            Writer.box("name", [0, 0, 0, 0], Array("iTunNORM".utf8)),
            Self.text(" 00000216")
        )
        let items = Self.box(Self.copyright("nam"), Self.text("Name"))
            + Writer.box("trkn", Self.data(0, [0, 0, 0, 3, 0, 12, 0, 0]))
            + Writer.box("disk", Self.data(0, [0, 0, 0, 1, 0, 2]))
            + Writer.box("gnre", Self.data(0, [0, 18]))
            + Writer.box("tmpo", Self.data(21, [0, 120]))
            + freeform
            + Self.box(Self.copyright("enc"), Self.text("Prism"))
            + Writer.box("covr", Self.data(13, [0xFF, 0xD8, 0xFF, 0x01]))
        let movie = Writer.box(
            "moov",
            Writer.box("udta", Self.meta(kind: "mdir", Writer.box("ilst", items)))
        )
        let source = DataByteSource(
            Data(Writer.box("ftyp", Array("M4A ".utf8), [0, 0, 0, 0]) + movie)
        )
        let file = try MP4File(source: source)
        let tags = file.tags
        #expect(tags.title == "Name")
        #expect(
            [tags.trackNumber, tags.trackCount, tags.discNumber, tags.discCount] == [3, 12, 1, 2]
        )
        #expect(tags.genre == "Rock", "gnre counts from one")
        #expect(tags.other == [
            MediaTagEntry(name: "BPM", value: "120"),
            MediaTagEntry(name: "iTunNORM", value: "00000216")
        ])
        #expect(file.encoder == "Prism", "©enc where there is no ©too, as FFmpeg reads it")
        let cover = try #require(tags.pictures.first)
        #expect(cover.mimeType == "image/jpeg" && cover.type == nil)
        #expect(try cover.data(from: source) == Data([0xFF, 0xD8, 0xFF, 0x01]))
    }

    @Test("©too wins the encoder, and ©enc beside it is listed")
    func encoders() throws {
        let items = Self.box(Self.copyright("too"), Self.text("Lavf61.7.100"))
            + Self.box(Self.copyright("enc"), Self.text("Someone"))
        let file = try Self.file(
            Writer.box(
                "moov",
                Writer.box("udta", Self.meta(kind: "mdir", Writer.box("ilst", items)))
            )
        )
        #expect(file.encoder == "Lavf61.7.100")
        #expect(file.tags.other == [MediaTagEntry(name: "ENCODEDBY", value: "Someone")])
    }

    @Test(
        "QuickTime's keyed items, as an iPhone writes them: numbered into the keys, in a meta with no version"
    )
    func keyed() throws {
        let names = [
            "com.apple.quicktime.make",
            "com.apple.quicktime.model",
            "com.apple.quicktime.title"
        ]
        let keys = Writer.box("keys", [0, 0, 0, 0], Writer.be32(names.count), names.flatMap {
            Writer.be32($0.utf8.count + 8) + Array("mdta".utf8) + Array($0.utf8)
        })
        let items = Self.box(Writer.be32(1), Self.text("Apple")) + Self.box(
            Writer.be32(2),
            Self.text("iPhone")
        )
            + Self.box(Writer.be32(3), Self.text("Clip")) + Self.box(
                Writer.be32(9),
                Self.text("no such key")
            )
        let file = try Self.file(
            Writer.box(
                "moov",
                Self.meta(kind: "mdta", fullBox: false, keys + Writer.box("ilst", items))
            )
        )
        #expect(file.tags.title == "Clip")
        #expect(file.tags.other == [
            MediaTagEntry(name: "com.apple.quicktime.make", value: "Apple"),
            MediaTagEntry(name: "com.apple.quicktime.model", value: "iPhone")
        ])
    }

    @Test(
        "QuickTime's old text atoms: Mac OS Roman under a Macintosh language, UTF-8 under a packed one"
    )
    func oldText() throws {
        let roman: [UInt8] = Array("Caf".utf8) + [0x8E]
        let name = Self.box(Self.copyright("nam"), Writer.be16(roman.count) + Writer.be16(0) + roman)
        let day = Self.box(
            Self.copyright("day"),
            Writer.be16(4) + Writer.be16(0x15C7) + Array("2001".utf8)
        )
        let software = Self.box(
            Self.copyright("swr"),
            Writer.be16(11) + Writer.be16(0) + Array("QuickTime 7".utf8)
        )
        let file = try Self.file(Writer.box("moov", Writer.box("udta", name + day + software)))
        #expect(file.tags.title == "Café")
        #expect(file.tags.date == "2001")
        #expect(file.encoder == "QuickTime 7")
        #expect(file.tags.other.isEmpty)
    }

    @Test("a movie with no tags has none, and its film reads as before")
    func none() throws {
        let file = try Self.file(Writer.box("moov", Writer.box("udta", [])))
        #expect(file.tags == MediaTags())
        #expect(file.encoder == nil)
    }
}
