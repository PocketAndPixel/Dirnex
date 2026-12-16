import Foundation
import Testing

@testable import DirnexCore

/// An MP3's tags written into its ID3v2 tag and its ID3v1 tag (PLAN.md §M46 ▸ Slice 6), planned in memory
/// and read back by the core's reader: in the tag's own length where its padding takes the edit, with
/// 4 KiB of padding where it does not, and in a new 2.3 tag where the file had none.
@Suite("MPEG audio metadata write")
struct MPEGAudioMetadataWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = SoundTestWriter

    @Test("FFmpeg's 2.4 tag: a shorter title goes into the tag's own length, and ID3v1 follows it")
    func inPlace() throws {
        let data = try Fixture.bytes("lavf-cbr.mp3")
        var edited = try Fixture.metadata(data)
        edited.title = "Track 3"
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(plan.edit.keepsLength)
        #expect(saved.count == data.count)
        #expect(Fixture.id3TagSize(saved) == Fixture.id3TagSize(data))
        let frames = Fixture.id3Frames(saved)
        #expect(
            frames.map(\.id) == [
                "TIT2",
                "TPE1",
                "TALB",
                "TPE2",
                "TDRC",
                "TCON",
                "TCOM",
                "COMM",
                "TCOP",
                "TRCK"
            ]
        )
        #expect(frames[0].body == Data([0]) + Data("Track 3".utf8), "Latin-1 holds it")
        #expect(frames.dropFirst().map(\.body) == Fixture.id3Frames(data).dropFirst().map(\.body))
        #expect(try Fixture.id3v1Tag(saved).title == "Track 3")
        #expect(try Fixture.id3v1Tag(saved).track == 7, "the rest of ID3v1 as it was")
        #expect(SoundMetadata(try Fixture.tags(saved)) == edited)
    }

    @Test("LAME's 2.3 tag has no padding: written with 4 KiB of it, every other frame byte for byte")
    func whole() throws {
        let data = try Fixture.bytes("lame-vbr.mp3")
        var edited = try Fixture.metadata(data)
        // Latin-1 takes half UTF-16's bytes: 29 of them held "Example Album", and now hold 28 letters.
        edited.album = "Example Album, Remastered!!"
        let fits = try #require(try Fixture.plan(edited, data))
        #expect(fits.plan.edit.keepsLength, "the frame written in Latin-1 is no longer than it was")
        edited.album = "Example Album, Remastered, 2024"
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(!plan.edit.keepsLength)
        let before = Fixture.id3Frames(data)
        let after = Fixture.id3Frames(saved)
        #expect(after.map(\.id) == before.map(\.id))
        for (old, new) in zip(before, after) where old.id != "TALB" {
            #expect(old.body == new.body, "\(old.id)")
        }
        let framesLength = after.reduce(0) { $0 + 10 + $1.body.count }
        #expect(Fixture.id3TagSize(saved) == 10 + framesLength + 4096)
        #expect(
            saved.suffix(from: Fixture.id3TagSize(saved)).dropLast(128) == data.suffix(
                from: Fixture.id3TagSize(data)
            ).dropLast(128)
        )
        #expect(
            try Fixture.id3v1Tag(saved).album == "Example Album, Remastered, 202",
            "cut to its 30 bytes"
        )
        let tags = try Fixture.tags(saved)
        #expect(tags.album == "Example Album, Remastered, 2024")
        #expect(tags.other == [
            MediaTagEntry(name: "CATALOGNUMBER", value: "EX-0001"),
            MediaTagEntry(name: "LENGTH", value: "250")
        ])
    }

    @Test(
        "A file with only ID3v1 gets a 2.3 tag of every field, since FFmpeg reads ID3v1 only without one"
    )
    func onlyID3v1() throws {
        let data = Fixture.mp3(
            nil,
            v1: Writer.id3v1(title: "Old", album: "Album", track: 3, genre: 17)
        )
        var edited = try Fixture.metadata(data)
        #expect(edited.title == "Old" && edited.genre == "Rock" && edited.date == "1999")
        edited.title = "New"
        edited.albumArtist = "Someone"
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(!plan.edit.keepsLength)
        let frames = Fixture.id3Frames(saved)
        #expect(frames.map(\.id) == ["TIT2", "TALB", "TPE2", "TRCK", "TYER", "TCON"])
        #expect(
            frames.map(\.body) == ["New", "Album", "Someone", "3", "1999", "Rock"].map { Data([0]) + Data(
                $0.utf8
            ) }
        )
        #expect(
            Fixture.id3TagSize(saved) == 10 + frames.reduce(0) { $0 + 10 + $1.body.count } + 4096
        )
        #expect(try Fixture.id3v1Tag(saved).title == "New")
        #expect(try Fixture.id3v1Tag(saved).album == "Album")
        #expect(SoundMetadata(try Fixture.tags(saved)) == edited)

        let bare = Fixture.mp3(nil)
        let tagged = try Fixture.saved(SoundMetadata(artist: "A"), bare).data
        #expect(Fixture.id3Frames(tagged).map(\.id) == ["TPE1"])
        #expect(tagged.suffix(from: Fixture.id3TagSize(tagged)) == bare)
    }

    @Test(
        "A track only ID3v1 holds survives a comment too long for ID3v1: ID3v1 cuts its copy to keep it"
    )
    func trackOnlyInID3v1() throws {
        let tag = Writer.tag(
            version: 3,
            Writer.frame("TIT2", Writer.latin1("Title")) + [UInt8](repeating: 0, count: 64)
        )
        let data = Fixture.mp3(tag, v1: Writer.id3v1(title: "Title", track: 3))
        var edited = try Fixture.metadata(data)
        #expect(edited.trackNumber == 3)
        edited.comment = String(repeating: "A long comment. ", count: 10)
        let saved = try Fixture.saved(edited, data).data
        #expect(try Fixture.tags(saved).trackNumber == 3)
        #expect(try Fixture.id3v1Tag(saved).track == 3)
        #expect(
            try Fixture.id3v1Tag(saved).comment == String(repeating: "A long comment. ", count: 2).prefix(
                28
            ).trimmingCharacters(in: .whitespaces)
        )
    }

    @Test("A genre given by number reads back as the table names it")
    func genreNumber() throws {
        let data = try Fixture.bytes("lavf-cbr.mp3")
        var edited = try Fixture.metadata(data)
        edited.genre = "(17)"
        let (saved, plan) = try Fixture.saved(edited, data)
        #expect(plan.expected.genre == "Rock")
        #expect(try Fixture.tags(saved).genre == "Rock")
        #expect(
            try Fixture.id3v1Tag(saved).genre == nil,
            "ID3v1 takes a name it knows, not a reference"
        )
    }
}
