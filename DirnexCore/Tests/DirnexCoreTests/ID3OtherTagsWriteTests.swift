import Foundation
import Testing

@testable import DirnexCore

/// An MP3's other tags written into its ID3v2 frames (PLAN.md §M46 ▸ Slice 14): a changed frame stays the
/// frame it was, and a new tag goes in the frame its name has in the tag's version, or in a `TXXX`.
@Suite("ID3 other tags write")
struct ID3OtherTagsWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = SoundTestWriter

    private static let room = [UInt8](repeating: 0, count: 512)

    private static func mp3(version: UInt8 = 3, _ frames: [[UInt8]]) -> Data {
        Fixture.mp3(Writer.tag(version: version, Array(frames.joined()) + room))
    }

    /// The file with `edit` made to its other tags, its frames and how its list then reads.
    private static func edited(
        _ data: Data,
        metadata: SoundMetadata? = nil,
        _ edit: (inout SoundOtherTags) -> Void
    ) throws -> (frames: [(id: String, body: Data)], other: [MediaTagEntry]) {
        var other = try Fixture.otherTags(data)
        edit(&other)
        let saved = try Fixture.saved(metadata ?? Fixture.metadata(data), other: other, data).data
        return (Fixture.id3Frames(saved).map { ($0.id, $0.body) }, try Fixture.tags(saved).other)
    }

    private static func add(_ name: String, _ value: String, to other: inout SoundOtherTags) {
        let row = other.addRow()
        other.setName(name, at: row)
        other.setValue(value, at: row)
    }

    @Test("A site's own tags, as a 2.3 file had them: the link changed as a link, the encoder gone")
    func siteTags() throws {
        let data = Self.mp3([
            Writer.frame("TIT2", Writer.latin1("T")),
            Writer.frame("WXXX", [0, 0] + Array("http://example.com".utf8)),
            Writer.frame("TENC", Writer.latin1("http://example.com")),
            Writer.frame("PRIV", Array("owner".utf8) + [0, 1, 2])
        ])
        let (frames, other) = try Self.edited(data) {
            #expect($0.rows.map(\.name) == ["WWW", "ENCODEDBY"])
            $0.setValue("http://example.org/a", at: 0)
            $0.removeRow(at: 1)
        }
        #expect(frames.map(\.id) == ["TIT2", "WXXX", "PRIV"])
        #expect(frames[1].body == Data([0, 0] + Array("http://example.org/a".utf8)))
        #expect(frames[2].body == Data(Array("owner".utf8) + [0, 1, 2]))
        #expect(other == [MediaTagEntry(name: "WWW", value: "http://example.org/a")])
    }

    @Test(
        "A changed frame keeps what is beside its value: a description, a language, its other values"
    )
    func keptParts() throws {
        let data = Self.mp3(version: 4, [
            Writer.frame("TXXX", Writer.utf8("Mood", "Calm", "Slow"), version: 4),
            Writer.frame("WXXX", [3] + Array("Shop".utf8) + [0] + Array("http://a".utf8), version: 4),
            Writer.frame(
                "USLT",
                [3] + Array("rusНазвание".utf8) + [0] + Array("a\nb".utf8),
                version: 4
            ),
            Writer.frame("COMM", [0] + Array("eng".utf8) + [0] + Array("Comment".utf8), version: 4),
            Writer.frame("COMM", [0] + Array("engNote".utf8) + [0] + Array("Other".utf8), version: 4),
            Writer.frame("TBPM", Writer.utf8("120"), version: 4)
        ])
        let (frames, other) = try Self.edited(data) {
            #expect($0.rows.map(\.name) == ["Mood", "Mood", "Shop", "UNSYNCEDLYRICS", "Note", "BPM"])
            $0.setValue("Тихо", at: 1)
            $0.setValue("http://b", at: 2)
            $0.setValue("a\nb\nc", at: 3)
            $0.setValue("Changed", at: 4)
        }
        #expect(frames.map(\.id) == ["TXXX", "WXXX", "USLT", "COMM", "COMM", "TBPM"])
        #expect(
            frames[0].body == Data(
                [3] + Array("Mood".utf8) + [0] + Array("Calm".utf8) + [0] + Array("Тихо".utf8)
            )
        )
        #expect(frames[1].body == Data([0] + Array("Shop".utf8) + [0] + Array("http://b".utf8)))
        #expect(
            frames[2].body == Data([3] + Array("rusНазвание".utf8) + [0] + Array("a\nb\nc".utf8))
        )
        #expect(frames[4].body == Data([0] + Array("engNote".utf8) + [0] + Array("Changed".utf8)))
        #expect(other.map(\.value) == ["Calm", "Тихо", "http://b", "a\nb\nc", "Changed", "120"])
    }

    @Test(
        "A new tag goes in the frame its name has in the version, else in a TXXX",
        arguments: [3, 4]
    )
    func added(version: UInt8) throws {
        let data = Self.mp3(
            version: version,
            [Writer.frame("TIT2", Writer.latin1("T"), version: Int(version))]
        )
        let (frames, other) = try Self.edited(data) {
            Self.add("bpm", "120", to: &$0)
            Self.add("MOOD", "Calm", to: &$0)
            Self.add("ORIGYEAR", "1999", to: &$0)
            Self.add("My tag", "Ж", to: &$0)
            Self.add("WWWARTIST", "http://a", to: &$0)
            Self.add("WWWPUBLISHER", "http://ж", to: &$0)
            Self.add("INVOLVEDPEOPLE", "Someone", to: &$0)
            Self.add("UNSYNCEDLYRICS", "a\nb", to: &$0)
        }
        let isNew = version == 4
        #expect(frames.map(\.id) == [
            "TIT2", "TBPM", isNew ? "TMOO" : "TXXX", isNew ? "TDOR" : "TORY", "TXXX", "WOAR",
            "TXXX", "TXXX",
            "USLT"
        ])
        #expect(frames[4].body.first == (isNew ? 3 : 1), "UTF-8 in 2.4, UTF-16 in 2.3")
        #expect(frames[5].body == Data("http://a".utf8), "a link has no encoding")
        #expect(other == [
            MediaTagEntry(name: "BPM", value: "120"), MediaTagEntry(name: "MOOD", value: "Calm"),
            MediaTagEntry(name: "ORIGYEAR", value: "1999"),
            MediaTagEntry(name: "My tag", value: "Ж"),
            MediaTagEntry(name: "WWWARTIST", value: "http://a"),
            MediaTagEntry(name: "WWWPUBLISHER", value: "http://ж"),
            MediaTagEntry(name: "INVOLVEDPEOPLE", value: "Someone"),
            MediaTagEntry(name: "UNSYNCEDLYRICS", value: "a\nb")
        ])
    }

    @Test(
        "A renamed tag takes the old one's place; a link stays a link, and letters a link cannot hold move it"
    )
    func renamed() throws {
        let data = Self.mp3([
            Writer.frame("TXXX", Writer.latin1("Tempo") + [0] + Array("120".utf8)),
            Writer.frame("WXXX", [0] + Array("Shop".utf8) + [0] + Array("http://a".utf8)),
            Writer.frame("WXXX", [0, 0] + Array("http://b".utf8)),
            Writer.frame("TSRC", Writer.latin1("XX1"))
        ])
        let (frames, other) = try Self.edited(data) {
            $0.setName("BPM", at: 0)
            $0.setName("Store", at: 1)
            $0.setValue("http://ж", at: 2)
        }
        #expect(frames.map(\.id) == ["TBPM", "WXXX", "TXXX", "TSRC"])
        #expect(frames[1].body == Data([0] + Array("Store".utf8) + [0] + Array("http://a".utf8)))
        #expect(other.map(\.name) == ["BPM", "Store", "WWW", "ISRC"])
        #expect(other[2].value == "http://ж")
    }

    @Test("A year beside the recording date: its day and month follow it, written or gone")
    func year() throws {
        let data = Self.mp3([
            Writer.frame("TDRC", Writer.latin1("2005")),
            Writer.frame("TYER", Writer.latin1("1999")),
            Writer.frame("TDAT", Writer.latin1("3112"))
        ])
        let dated = try Self.edited(data) {
            #expect($0.original == [MediaTagEntry(name: "YEAR", value: "1999-12-31")])
            $0.setValue("2000-01-02", at: 0)
        }
        #expect(dated.frames.map(\.id) == ["TDRC", "TYER", "TDAT"])
        #expect(dated.other == [MediaTagEntry(name: "YEAR", value: "2000-01-02")])
        let bare = try Self.edited(data) { $0.setValue("2001", at: 0) }
        #expect(bare.frames.map(\.id) == ["TDRC", "TYER"])
        let gone = try Self.edited(data) { $0.removeRow(at: 0) }
        #expect(gone.frames.map(\.id) == ["TDRC"] && gone.other.isEmpty)
    }

    @Test("A file with no ID3v2 tag gets one; a tag in a shape the writer leaves alone has no table")
    func noTag() throws {
        let (frames, other) = try Self.edited(Fixture.mp3(nil)) { Self.add("BPM", "120", to: &$0) }
        #expect(frames.map(\.id) == ["TBPM"] && other == [MediaTagEntry(name: "BPM", value: "120")])

        let old = Fixture.mp3(Writer.tag(version: 2, Writer.frame22("TBP", Writer.latin1("120"))))
        #expect(try Fixture.tags(old).other == [MediaTagEntry(name: "BPM", value: "120")])
        #expect(try Fixture.song(old).otherTags(source: DataByteSource(old)) == nil)
    }
}
