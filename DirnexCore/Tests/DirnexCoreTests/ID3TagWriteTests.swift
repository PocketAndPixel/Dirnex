import Foundation
import Testing

@testable import DirnexCore

/// The frames an edit of an MP3's tags writes (PLAN.md §M46 ▸ Slice 6): 2.3's dates, each version's text
/// encodings, a comment's language and description, a position's width, the tags left alone, and the
/// ID3v1 tag at the end.
@Suite("ID3 tag write")
struct ID3TagWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = SoundTestWriter

    @Test("In 2.3 a full date is TYER and TDAT; a year alone takes the old TDAT with it")
    func dates() throws {
        let tag = Writer.tag(
            version: 3,
            Writer.frame("TYER", Writer.latin1("2001")) + Writer.frame("TDAT", Writer.latin1("0102"))
                + [UInt8](repeating: 0, count: 256)
        )
        let data = Fixture.mp3(tag)
        #expect(try Fixture.tags(data).date == "2001-02-01")
        var edited = try Fixture.metadata(data)
        edited.date = "2024-05-17"
        let full = try Fixture.saved(edited, data).data
        #expect(Fixture.id3Frames(full).map(\.id) == ["TYER", "TDAT"])
        #expect(
            Fixture.id3Frames(full).map(\.body) == [
                Data([0]) + Data("2024".utf8),
                Data([0]) + Data("1705".utf8)
            ]
        )
        #expect(try Fixture.tags(full).date == "2024-05-17")

        edited.date = "2024"
        let year = try Fixture.saved(edited, data).data
        #expect(Fixture.id3Frames(year).map(\.id) == ["TYER"])
        #expect(try Fixture.tags(year).date == "2024")
    }

    @Test("A text Latin-1 cannot hold goes in UTF-16 in 2.3 and UTF-8 in 2.4")
    func encodings() throws {
        for version: UInt8 in [3, 4] {
            let tag = Writer.tag(
                version: version,
                Writer.frame("TIT2", Writer.latin1("Old"), version: Int(version)) + [UInt8](
                    repeating: 0,
                    count: 64
                )
            )
            let data = Fixture.mp3(tag)
            var edited = try Fixture.metadata(data)
            edited.title = "Третий"
            let saved = try Fixture.saved(edited, data).data
            let body = try #require(Fixture.id3Frames(saved).first?.body)
            if version == 3 {
                #expect(
                    body == Data([1, 0xFF, 0xFE]) + Data(
                        "Третий".data(using: .utf16LittleEndian) ?? Data()
                    )
                )
            } else {
                #expect(body == Data([3]) + Data("Третий".utf8))
            }
            #expect(try Fixture.tags(saved).title == "Третий")
        }
    }

    @Test("A comment keeps its language and its description; an iTunes figure is never one")
    func comment() throws {
        let described = [1] + Array("ukr".utf8) + Array("note".utf8) + [0] + Array("old".utf8)
        let itunes = [0] + Array("eng".utf8) + Array("iTunNORM".utf8) + [0] + Array(" 0000".utf8)
        let tag = Writer.tag(
            version: 3,
            Writer.frame("COMM", [0] + Array(itunes.dropFirst()))
                + Writer.frame("COMM", [0] + Array(described.dropFirst()))
                + [UInt8](repeating: 0, count: 128)
        )
        let data = Fixture.mp3(tag)
        #expect(try Fixture.tags(data).comment == "old")
        var edited = try Fixture.metadata(data)
        edited.comment = "new"
        let saved = try Fixture.saved(edited, data).data
        let frames = Fixture.id3Frames(saved)
        #expect(frames.count == 2)
        #expect(frames[0].body == Data([0] + Array(itunes.dropFirst())), "iTunes' figure as it was")
        #expect(
            frames[1].body == Data(
                [0] + Array("ukr".utf8) + Array("note".utf8) + [0] + Array("new".utf8)
            )
        )
        #expect(try Fixture.tags(saved).comment == "new")
    }

    @Test("A zero-padded track keeps its width, and a count with no number is refused")
    func positions() throws {
        let tag = Writer.tag(
            version: 3,
            Writer.frame("TRCK", Writer.latin1("03/12")) + [UInt8](repeating: 0, count: 64)
        )
        let data = Fixture.mp3(tag)
        var edited = try Fixture.metadata(data)
        edited.trackNumber = 4
        let saved = try Fixture.saved(edited, data).data
        #expect(Fixture.id3Frames(saved).first?.body == Data([0]) + Data("04/12".utf8))
        edited.trackNumber = nil
        #expect(throws: SoundEditRefusal.countWithoutNumber) { try Fixture.plan(edited, data) }
    }

    @Test(
        "Refused: a 2.2 tag, one unsynchronised as a whole, one with an extended header or a footer"
    )
    func unusual() throws {
        let tags: [[UInt8]] = [
            Writer.tag(
                version: 2,
                Writer.frame22("TT2", Writer.latin1("Old")) + [UInt8](repeating: 0, count: 16)
            ),
            Writer.tag(version: 3, flags: 0x80, Writer.frame("TIT2", Writer.latin1("Old")) + [0, 0]),
            Writer.tag(
                version: 3,
                flags: 0x40,
                [0, 0, 0, 6, 0, 0, 0, 0, 0, 0] + Writer.frame("TIT2", Writer.latin1("Old"))
            ),
            Writer.tag(
                version: 4,
                flags: 0x10,
                Writer.frame("TIT2", Writer.latin1("Old"), version: 4)
            )
        ]
        for tag in tags {
            let data = Fixture.mp3(tag)
            #expect(throws: SoundEditRefusal.unusualTag) { try Fixture.plan(
                SoundMetadata(title: "New"),
                data
            ) }
        }
    }

    @Test(
        "ID3v1: a text Latin-1 cannot hold is left out, a genre goes by its number, and a track only with room"
    )
    func id3v1() throws {
        let bytes = Data(Writer.id3v1(title: "Old", track: 3, genre: 255))
        var edited = SoundMetadata(title: "Третий", trackNumber: 3, genre: "Rock", comment: "short")
        var tag = try #require(
            ID3v1Tag(ID3v1Tag.edited(bytes, edited: edited, changes: [.title, .genre, .comment]))
        )
        #expect(tag.title == nil)
        #expect(tag.genre == "Rock")
        #expect(tag.comment == "short" && tag.track == 3)

        edited.comment = String(repeating: "c", count: 29)
        tag = try #require(ID3v1Tag(ID3v1Tag.edited(bytes, edited: edited, changes: [.comment])))
        #expect(
            tag.comment == String(repeating: "c", count: 28) && tag.track == 3,
            "ID3v2 holds the comment whole"
        )

        var full = [UInt8](Writer.id3v1(title: "Old"))
        full.replaceSubrange(97..<127, with: [UInt8](repeating: UInt8(ascii: "c"), count: 30))
        edited.comment = String(repeating: "c", count: 30)
        tag = try #require(ID3v1Tag(ID3v1Tag.edited(Data(full), edited: edited, changes: [.track])))
        #expect(
            tag.comment == edited.comment && tag.track == nil,
            "a comment left as it was keeps its 30 bytes"
        )

        edited.trackNumber = 300
        edited.comment = nil
        tag = try #require(
            ID3v1Tag(ID3v1Tag.edited(bytes, edited: edited, changes: [.track, .comment]))
        )
        #expect(tag.track == nil, "past what a byte holds")

        edited.date = "1987-06-05"
        tag = try #require(ID3v1Tag(ID3v1Tag.edited(bytes, edited: edited, changes: [.date])))
        #expect(tag.year == "1987")
    }
}
