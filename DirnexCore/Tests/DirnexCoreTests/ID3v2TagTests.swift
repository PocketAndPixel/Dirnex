import Foundation
import Testing

@testable import DirnexCore

/// ID3v2 as the core reads it (PLAN.md §M46 ▸ Slice 2), on tags minted for what neither FFmpeg nor LAME
/// writes: version 2.2, unsynchronisation, iTunes' plain 2.4 sizes, 2.3's numbered genres and dates
/// split in two.
@Suite("ID3v2 tags")
struct ID3v2TagTests {
    typealias Writer = SoundTestWriter

    /// What `tag` says, read through an MP3 of three frames after it.
    static func tags(_ tag: [UInt8], after: [UInt8] = []) throws -> MediaTags {
        let stream = Writer.mpegFrame() + Writer.mpegFrame() + Writer.mpegFrame()
        return try MPEGAudioFile(source: DataByteSource(Data(tag + stream + after))).tags()
    }

    @Test(
        "2.3: Latin-1, UTF-16 either way round, a date in TYER and TDAT, a track with its count, padding"
    )
    func version3() throws {
        let body = Writer.frame("TIT2", Writer.latin1("Caf\u{E9}"))
            + Writer.frame("TPE1", Writer.utf16("Бонк"))
            + Writer.frame(
                "TALB",
                [1, 0xFE, 0xFF] + Array("Album".utf16.flatMap { [UInt8($0 >> 8), UInt8($0 & 0xFF)] })
            )
            + Writer.frame("TYER", Writer.latin1("2005"))
            + Writer.frame("TDAT", Writer.latin1("1703"))
            + Writer.frame("TRCK", Writer.latin1("03/12"))
            + Writer.frame("PRIV", Array("WM/Provider".utf8) + [0, 1, 2, 3])
            + [UInt8](repeating: 0, count: 100)
        let tags = try Self.tags(Writer.tag(version: 3, body))
        #expect(tags.title == "Café")
        #expect(tags.artist == "Бонк")
        #expect(tags.album == "Album", "UTF-16 after a big-endian mark")
        #expect(tags.date == "2005-03-17", "TDAT is day then month")
        #expect([tags.trackNumber, tags.trackCount] == [3, 12])
        #expect(tags.other.isEmpty, "PRIV is binary, and TDAT went into the date")
    }

    @Test(
        "2.3's genres: references, a refinement, a remix, an escaped parenthesis, a number past the table"
    )
    func genres() {
        #expect(ID3v2Tag.genres("(17)(13)") == ["Rock", "Pop"])
        #expect(ID3v2Tag.genres("(13)Pop") == ["Pop"])
        #expect(
            ID3v2Tag.genres("(4)Eurodisco") == ["Eurodisco"],
            "text after a reference refines it"
        )
        #expect(ID3v2Tag.genres("(RX)(CR)") == ["Remix", "Cover"])
        #expect(ID3v2Tag.genres("((Bracketed)") == ["(Bracketed)"])
        #expect(ID3v2Tag.genres("(999)") == ["(999)"], "no genre 999: shown as written")
        #expect(ID3v2Tag.genres("13") == ["Pop"], "2.4's bare number")
        #expect(ID3v2Tag.genres("RX") == ["Remix"])
        #expect(ID3v2Tag.genres("Darkwave") == ["Darkwave"])
        #expect(
            ID3Genre.name(191) == "Psybient" && ID3Genre.name(192) == nil && ID3Genre.name(255) == nil
        )
    }

    @Test(
        "2.4: several values in a frame, numbered genres, TDRC, and TYER kept apart when TDRC differs"
    )
    func version4() throws {
        let body = Writer.frame("TPE1", Writer.utf8("First", "Second", "First"), version: 4)
            + Writer.frame("TCON", Writer.utf8("13", "RX", "Shoegaze"), version: 4)
            + Writer.frame("TDRC", Writer.utf8("2005-03-17T10:00"), version: 4)
            + Writer.frame("TYER", Writer.utf8("2004"), version: 4)
            + Writer.frame("TBPM", Writer.utf8("120"), version: 4)
        let tags = try Self.tags(Writer.tag(version: 4, body))
        #expect(tags.artist == "First; Second", "a repeated value once")
        #expect(tags.genre == "Pop; Remix; Shoegaze")
        #expect(tags.date == "2005-03-17T10:00")
        #expect(tags.other == [
            MediaTagEntry(name: "YEAR", value: "2004"),
            MediaTagEntry(name: "BPM", value: "120")
        ])
    }

    @Test(
        "comments: the one with no description is the comment; iTunes' figures and the rest are listed"
    )
    func comments() throws {
        func comment(_ description: String, _ text: String) -> [UInt8] {
            Writer.frame(
                "COMM",
                [0] + Array("eng".utf8) + Array(description.utf8) + [0] + Array(text.utf8)
            )
        }
        let body = comment("iTunNORM", " 00000216 000001F7") + comment("ID3v1 Comment", "old")
            + comment("", "The comment") + Writer.frame(
                "TXXX",
                [0] + Array("CATALOG".utf8) + [0] + Array("X1".utf8)
            )
            + Writer.frame("WXXX", [0, 0] + Array("https://example.com".utf8))
            + Writer.frame("USLT", [0] + Array("eng".utf8) + [0] + Array("La la la".utf8))
        let tags = try Self.tags(Writer.tag(version: 3, body))
        #expect(tags.comment == "The comment")
        #expect(tags.other == [
            MediaTagEntry(name: "iTunNORM", value: "00000216 000001F7"),
            MediaTagEntry(name: "ID3v1 Comment", value: "old"),
            MediaTagEntry(name: "CATALOG", value: "X1"),
            MediaTagEntry(name: "WWW", value: "https://example.com"),
            MediaTagEntry(name: "UNSYNCEDLYRICS", value: "La la la")
        ])
    }

    @Test("2.2: three-letter frames read as 2.3's, and a PIC naming its format in three letters")
    func version2() throws {
        let picture: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 1, 2, 3]
        let body = Writer.frame22("TT2", Writer.latin1("Old"))
            + Writer.frame22("TCO", Writer.latin1("(9)"))
            + Writer.frame22("COM", [0] + Array("eng".utf8) + [0] + Array("Hi".utf8))
            + Writer.frame22(
                "PIC",
                [0] + Array("PNG".utf8) + [3] + Array("front".utf8) + [0] + picture
            )
        let tag = Writer.tag(version: 2, body)
        let tags = try Self.tags(tag)
        #expect(tags.title == "Old" && tags.genre == "Metal" && tags.comment == "Hi")
        let cover = try #require(tags.pictures.first)
        #expect(cover.type == 3 && cover.mimeType == "image/png" && cover.description == "front")
        let stream = Writer.mpegFrame() + Writer.mpegFrame() + Writer.mpegFrame()
        #expect(try cover.data(from: DataByteSource(Data(tag + stream))) == Data(picture))
    }

    @Test(
        "2.3 unsynchronised as a whole: read whole, put back, and the picture found and put back too"
    )
    func wholeTagUnsynchronised() throws {
        let picture: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0xFF, 0x00, 0x42, 0xFF]
        let frames = Writer.frame("TIT2", Writer.latin1("\u{FF}fter"))
            + Writer.frame("APIC", [0] + Array("image/jpeg".utf8) + [0, 3, 0] + picture)
            + Writer.frame("TALB", Writer.latin1("Last"))
        let tag = Writer.tag(version: 3, flags: 0x80, Writer.unsynchronised(frames))
        let stream = Writer.mpegFrame() + Writer.mpegFrame() + Writer.mpegFrame()
        let source = DataByteSource(Data(tag + stream))
        let tags = try MPEGAudioFile(source: source).tags()
        #expect(tags.title == "\u{FF}fter")
        #expect(tags.album == "Last", "the frames after the picture are where their sizes say")
        let cover = try #require(tags.pictures.first)
        #expect(cover.isUnsynchronised)
        #expect(try cover.data(from: source) == Data(picture))
    }

    @Test("2.4 frames unsynchronised one by one, with the data length before them")
    func frameUnsynchronised() throws {
        let picture: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0, 0xFF, 0x00, 0x7F]
        // UTF-16, the MIME type, the front cover, "A" after a little-endian mark, its two-byte end.
        let content = [1] + Array("image/jpeg".utf8) + [0, 3] + [0xFF, 0xFE, 0x41, 0, 0, 0] + picture
        let stored = Writer.synchsafe(content.count) + Writer.unsynchronised(content)
        let body = Writer.frame("APIC", stored, version: 4, flags: [0, 0x03])
            + Writer.frame("TIT2", Writer.utf8("After"), version: 4)
        let tag = Writer.tag(version: 4, body)
        let stream = Writer.mpegFrame() + Writer.mpegFrame() + Writer.mpegFrame()
        let source = DataByteSource(Data(tag + stream))
        let tags = try MPEGAudioFile(source: source).tags()
        #expect(tags.title == "After")
        let cover = try #require(tags.pictures.first)
        #expect(cover.description == "A", "a UTF-16 description whose mark held an FF")
        #expect(try cover.data(from: source) == Data(picture))
    }

    @Test("iTunes' 2.4 with plain sizes: a size that only adds up read plainly is read plainly")
    func plainSizes() throws {
        let long = Writer.latin1(String(repeating: "a", count: 255))
        let body = Writer.frame("TIT2", long, version: 4, plainSize: true)
            + Writer.frame("TALB", Writer.latin1("Next"), version: 4, plainSize: true)
        let tags = try Self.tags(Writer.tag(version: 4, body))
        #expect(tags.title == String(repeating: "a", count: 255))
        #expect(tags.album == "Next")
    }

    @Test(
        "an extended header is stepped over; a compressed frame is skipped; a frame that is not one ends it"
    )
    func extendedHeaderAndSkips() throws {
        let extended = MP4TestWriter.be32(6) + [0, 0, 0, 0, 0, 0]
        let body = extended + Writer.frame("TIT2", [0, 0x78, 0x9C], flags: [0, 0x80])
            + Writer.frame("TALB", Writer.latin1("Kept")) + Array("junk".utf8) + [
                0,
                0,
                0,
                9,
                0,
                0,
                1,
                2,
                3,
                4
            ]
        let tags = try Self.tags(Writer.tag(version: 3, flags: 0x40, body))
        #expect(tags.title == nil, "compressed, so not read")
        #expect(tags.album == "Kept")
        #expect(tags.other.isEmpty)
    }

    @Test("ID3v1 fills only what ID3v2 left empty, and loses quietly where both say something")
    func id3v1() throws {
        let tag = Writer.tag(
            version: 3,
            Writer.frame("TIT2", Writer.latin1("A title longer than thirty bytes"))
        )
        let tags = try Self.tags(
            tag,
            after: Writer.id3v1(
                title: "A title longer than thirty byt",
                album: "Only here",
                track: 4,
                genre: 12
            )
        )
        #expect(tags.title == "A title longer than thirty bytes")
        #expect(tags.album == "Only here")
        #expect(tags.trackNumber == 4)
        #expect(tags.genre == "Other")
        #expect(tags.date == "1999")
        #expect(tags.other.isEmpty)
    }

    @Test("not a tag: the wrong magic, a version past 4, a size byte with its top bit set")
    func notTags() throws {
        for bytes in [
            Array("ID4".utf8) + [3, 0, 0, 0, 0, 0, 10],
            Array("ID3".utf8) + [5, 0, 0, 0, 0, 0, 10],
            Array("ID3".utf8) + [3, 0, 0, 0, 0, 0x80, 10]
        ] {
            #expect(
                try ID3v2Tag.length(
                    at: 0,
                    in: DataByteSource(Data(bytes + [UInt8](repeating: 0, count: 20)))
                ) == nil
            )
        }
    }

    @Test("a picture's place in a body put back counts every zero taken out before it")
    func storedIndex() {
        let stored: [UInt8] = [0xFF, 0x00, 0xE0, 0xFF, 0x00, 0x00, 0x41]
        let (body, removed) = ID3v2Tag.resynchronise(Data(stored))
        #expect([UInt8](body) == [0xFF, 0xE0, 0xFF, 0x00, 0x41])
        #expect(removed == [1, 4])
        #expect(
            (0..<body.count).map { ID3v2Tag.storedIndex($0, removed: removed) } == [0, 2, 3, 5, 6]
        )
    }
}
