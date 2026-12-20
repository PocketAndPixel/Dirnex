import Foundation
import Testing

@testable import DirnexCore

/// An M4A's other tags written into iTunes' items (PLAN.md §M46 ▸ Slice 14): a number stays a number where
/// the value is one, and a tag with no item of its own goes in a freeform one.
@Suite("MP4 other tags write")
struct MP4OtherTagsWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = MP4TestWriter

    private static func item(_ type: String, _ data: [UInt8]...) -> [UInt8] {
        MP4Edit.box(type, Array(data.joined())).bytes
    }

    private static func text(_ value: String) -> [UInt8] {
        MP4Edit.data(type: 1, Array(value.utf8))
    }

    private static func freeform(_ name: String, _ values: String...) -> [UInt8] {
        let head = MP4Edit.box("mean", [0, 0, 0, 0] + Array("com.example".utf8)).bytes
            + MP4Edit.box("name", [0, 0, 0, 0] + Array(name.utf8)).bytes
        return MP4Edit.box("----", head + values.flatMap(text)).bytes
    }

    /// FFmpeg's M4A, whose `moov` is last, with `items` in the place of its own.
    private static func m4a(_ items: [[UInt8]]) throws -> Data {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let range = try Fixture.box(["moov"], in: data)
        var moov = MP4Edit(bytes: [UInt8](data[range.start..<range.end]))
        let userData = try #require(moov.children(of: nil).first { $0.type == "udta" })
        let meta = try #require(moov.children(of: userData).first { $0.type == "meta" })
        let list = try #require(moov.children(of: meta).first { $0.type == "ilst" })
        try moov.splice(
            list.start..<list.end,
            with: MP4Edit.box("ilst", Array(items.joined())).bytes,
            ancestors: [moov.root, userData, meta]
        )
        return data[..<range.start] + Data(moov.bytes) + data[range.end...]
    }

    /// A file once edited, its items' names and how its list then reads.
    private struct Edited {
        let data: Data
        let items: [String]
        let other: [MediaTagEntry]
    }

    private static func edited(
        _ data: Data,
        _ edit: (inout SoundOtherTags) -> Void
    ) throws -> Edited {
        var other = try Fixture.otherTags(data)
        edit(&other)
        let saved = try Fixture.saved(Fixture.metadata(data), other: other, data).data
        return Edited(
            data: saved,
            items: try Fixture.items(saved),
            other: try Fixture.tags(saved).other
        )
    }

    private static func add(_ name: String, _ value: String, to other: inout SoundOtherTags) {
        let row = other.addRow()
        other.setName(name, at: row)
        other.setValue(value, at: row)
    }

    @Test(
        "A number keeps its type and width, and a value that is no such number goes in a freeform item"
    )
    func numbers() throws {
        let tempo = MP4Edit.data(type: 21, [0, 120])
        let data = try Self.m4a([
            Self.item("©nam", Self.text("T")), Self.item("tmpo", tempo),
            Self.item("cpil", MP4Edit.data(type: 21, [1]))
        ])
        let whole = try Self.edited(data) { $0.setValue("300", at: 0) }
        #expect(whole.items == ["©nam", "tmpo", "cpil"])
        let box = try Fixture.box(["moov", "udta", "meta", "ilst", "tmpo"], in: whole.data)
        #expect(
            whole.data[box.start..<box.end] == Data(
                Self.item("tmpo", MP4Edit.data(type: 21, [1, 44]))
            )
        )

        let odd = try Self.edited(data) {
            $0.setValue("120.5", at: 0)
            $0.setValue("300", at: 1)
        }
        #expect(odd.items == ["©nam", "----", "----"], "neither fits its item")
        #expect(odd.other == [
            MediaTagEntry(name: "BPM", value: "120.5"),
            MediaTagEntry(name: "COMPILATION", value: "300")
        ])
        let zeros = try Self.edited(data) { $0.setValue("007", at: 0) }
        #expect(zeros.items == ["©nam", "----", "cpil"], "it would read back as 7")
    }

    @Test("A new tag goes in the item its name has, else in iTunes' freeform one")
    func added() throws {
        let data = try Self.m4a([Self.item("©nam", Self.text("T"))])
        let added = try Self.edited(data) {
            Self.add("bpm", "120", to: &$0)
            Self.add("COMPILATION", "yes", to: &$0)
            Self.add("UNSYNCEDLYRICS", "a\nb", to: &$0)
            Self.add("DESCRIPTION", "D", to: &$0)
            Self.add("Настроение", "тихо", to: &$0)
            Self.add("ENCODEDBY", "E", to: &$0)
        }
        #expect(added.items == ["©nam", "tmpo", "----", "©lyr", "desc", "----", "----"])
        #expect(added.other == [
            MediaTagEntry(name: "BPM", value: "120"),
            MediaTagEntry(name: "COMPILATION", value: "yes"),
            MediaTagEntry(name: "UNSYNCEDLYRICS", value: "a\nb"),
            MediaTagEntry(name: "DESCRIPTION", value: "D"),
            MediaTagEntry(name: "Настроение", value: "тихо"),
            MediaTagEntry(name: "ENCODEDBY", value: "E")
        ])
    }

    @Test(
        "One value of several changes or goes, beside the item's own name and what it holds unlisted"
    )
    func severalValues() throws {
        let hidden = MP4Edit.data(type: 0, [1, 2, 3])
        var several = Self.freeform("ARTISTS", "A", "B", "C")
        several = MP4Edit.box("----", Array(several[8...]) + hidden).bytes
        let data = try Self.m4a([several, Self.freeform("MOOD", "Calm")])
        let edited = try Self.edited(data) {
            $0.setValue("Ж", at: 1)
            $0.removeRow(at: 2)
            $0.setName("Feeling", at: 2)
        }
        #expect(edited.items == ["----", "----"])
        #expect(edited.other == [
            MediaTagEntry(name: "ARTISTS", value: "A"), MediaTagEntry(name: "ARTISTS", value: "Ж"),
            MediaTagEntry(name: "Feeling", value: "Calm")
        ])
        let first = try Fixture.box(["moov", "udta", "meta", "ilst", "----"], in: edited.data)
        let expected = Self.freeform("ARTISTS", "A", "Ж")
        #expect(
            edited.data[first.start..<first.end] == Data(
                MP4Edit.box("----", Array(expected[8...]) + hidden).bytes
            )
        )
    }

    @Test("Who encoded it, beside the encoder: listed last, changed in its item, renamed at the end")
    func encodedBy() throws {
        let data = try Self.m4a([
            Self.item("©enc", Self.text("Someone")), Self.item("©too", Self.text("Encoder 1")),
            Self.freeform("MOOD", "Calm")
        ])
        let changed = try Self.edited(data) {
            #expect($0.rows.map(\.name) == ["MOOD", "ENCODEDBY"])
            $0.setValue("Someone else", at: 1)
            Self.add("BPM", "90", to: &$0)
        }
        #expect(changed.items == ["©enc", "©too", "----", "tmpo"])
        #expect(changed.other.map(\.value) == ["Calm", "90", "Someone else"])
        let renamed = try Self.edited(data) { $0.setName("Ripper", at: 1) }
        #expect(renamed.items == ["©too", "----", "----"])
        #expect(renamed.other.map(\.name) == ["MOOD", "Ripper"])
        let gone = try Self.edited(data) { $0.removeRow(at: 1) }
        #expect(gone.items == ["©too", "----"])
    }

    @Test("A genre by its number, beside another by its name, takes a new value in a freeform item")
    func genreNumber() throws {
        let data = try Self.m4a([
            Self.item("©gen", Self.text("Jazz")), Self.item("gnre", MP4Edit.data(type: 0, [0, 18]))
        ])
        let edited = try Self.edited(data) {
            #expect($0.original == [MediaTagEntry(name: "gnre", value: "Rock")])
            $0.setValue("5", at: 0)
        }
        #expect(edited.items == ["©gen", "----"], "as a number it would read as the genre before it")
        #expect(edited.other == [MediaTagEntry(name: "gnre", value: "5")])
    }

    @Test(
        "A file that keeps some where a film does has no table, and one with no tags gets its first"
    )
    func forms() throws {
        let data = try Self.m4a([Self.freeform("MOOD", "Calm")])
        let moov = try Fixture.box(["moov"], in: data)
        let userData = try Fixture.box(["moov", "udta"], in: data)
        let old = MP4Edit.box("©swf", Writer.be16(1) + Writer.be16(0x55C4) + Array("x".utf8)).bytes
        let both = Fixture.inserting(old, into: data, at: userData.end, growing: [moov, userData])
        #expect(try Fixture.tags(both).other.count == 2)
        #expect(try Fixture.song(both).otherTags(source: DataByteSource(both)) == nil)

        let first = try Self.edited(Self.m4a([])) { Self.add("MOOD", "Calm", to: &$0) }
        #expect(first.items == ["----"])
    }
}
