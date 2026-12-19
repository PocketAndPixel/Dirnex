import Foundation
import Testing

@testable import DirnexCore

/// A song's other tags as Get Info's table edits them (PLAN.md §M46 ▸ Slice 14): what counts as a change,
/// which rows cannot be saved and why, and the name a tag is listed under.
@Suite("Sound other tags")
struct SoundOtherTagsTests {
    private static func tags(_ form: SoundOtherTags.Form, _ pairs: (String, String)...) -> SoundOtherTags {
        SoundOtherTags(
            form: form,
            read: pairs.map { .init(tag: MediaTagEntry(name: $0.0, value: $0.1), field: nil) }
        )
    }

    private static func adding(_ name: String, _ value: String, to tags: SoundOtherTags) -> SoundOtherTags {
        var tags = tags
        let row = tags.addRow()
        tags.setName(name, at: row)
        tags.setValue(value, at: row)
        return tags
    }

    @Test(
        "A value, a name, a tag added and one taken away are changes; spaces and an empty row are not"
    )
    func changes() {
        let read = Self.tags(.id3, ("BPM", "120"), ("ISRC", "XX1"))
        #expect(!read.hasChanges && read.isValid)

        var edited = read
        edited.setValue(" 120 ", at: 0)
        #expect(!edited.hasChanges, "as the reader would give it back")
        edited.setValue("121", at: 0)
        #expect(edited.hasChanges)
        edited.setValue("120", at: 0)
        edited.setName("TEMPO", at: 0)
        #expect(edited.hasChanges)

        edited = read
        edited.addRow()
        #expect(!edited.hasChanges && edited.isValid, "an empty row adds nothing")
        edited.setName("MOOD", at: 2)
        #expect(!edited.hasChanges && edited.isValid, "nor does a name with no value")
        edited.setValue("Calm", at: 2)
        #expect(edited.hasChanges && edited.isValid)
        edited.removeRow(at: 2)
        #expect(!edited.hasChanges)

        edited.removeRow(at: 0)
        #expect(edited.hasChanges && edited.isValid)
        edited = read
        edited.setValue("", at: 1)
        #expect(edited.hasChanges && edited.isValid, "an emptied value takes its tag away")
    }

    @Test("A value needs a name, and a name Get Info shows as a field is not one of these")
    func names() {
        for form in [SoundOtherTags.Form.vorbis, .id3, .mpeg4] {
            let read = Self.tags(form, ("ISRC", "XX1"))
            #expect(Self.adding(" ", "x", to: read).problem(at: 1) == .noName)
            for name in ["TITLE", "Album Artist", "year", "COPYRIGHT", "label"] {
                #expect(Self.adding(name, "x", to: read).problem(at: 1) == .nameHasField, "\(name)")
            }
            #expect(Self.adding("MOOD", "x", to: read).problem(at: 1) == nil)
            let comment = Self.adding("DESCRIPTION", "x", to: read).problem(at: 1)
            #expect(
                comment == (form == .vorbis ? .nameHasField : nil),
                "FLAC's comment, elsewhere a tag"
            )
        }
        #expect(
            Self.adding("COVERART", "x", to: Self.tags(.vorbis)).problem(at: 0) == .nameHasField,
            "a picture in text"
        )
    }

    @Test("FLAC takes a name twice, in ASCII without \"=\"; ID3 and MP4 take any name, once")
    func repeats() {
        let flac = Self.tags(.vorbis, ("PERFORMER", "A"))
        #expect(Self.adding("performer", "B", to: flac).isValid)
        #expect(Self.adding("Настроение", "x", to: flac).problem(at: 1) == .nameNotAllowed)
        #expect(Self.adding("A=B", "x", to: flac).problem(at: 1) == .nameNotAllowed)
        for form in [SoundOtherTags.Form.id3, .mpeg4] {
            let read = Self.tags(form, ("PERFORMER", "A"))
            #expect(Self.adding("performer", "B", to: read).problem(at: 1) == .nameTaken)
            #expect(Self.adding("Настроение", "x", to: read).isValid)
            #expect(Self.adding("A=B", "x", to: read).isValid)
            var moved = Self.adding("PERFORMER", "B", to: read)
            moved.removeRow(at: 0)
            #expect(moved.isValid, "the row that had the name is gone")
        }
    }

    @Test("Rows as the file has them stand, two of one name and a field's name among them")
    func untouched() {
        var read = Self.tags(
            .id3,
            ("ORIGYEAR", "1999"),
            ("ORIGYEAR", "2000"),
            ("YEAR", "2001"),
            ("X", "1")
        )
        read.setValue("2", at: 3)
        #expect(read.isValid && read.hasChanges)
        read.setValue("2002", at: 2)
        #expect(read.isValid, "its value can change under the name it has")
    }

    @Test("A track that is no number is listed, and cannot become one here")
    func position() {
        var read = SoundOtherTags(
            form: .vorbis,
            read: [.init(tag: MediaTagEntry(name: "TRACKNUMBER", value: "A1"), field: .track)]
        )
        read.setValue("B2", at: 0)
        #expect(read.isValid)
        read.setValue("3", at: 0)
        #expect(read.problem(at: 0) == .nameHasField)
    }

    @Test("A name with a place of its own is listed in that place's spelling")
    func canonicalNames() {
        #expect(Self.tags(.id3).canonicalName(" bpm ") == "BPM")
        #expect(Self.tags(.mpeg4).canonicalName("unsyncedlyrics") == "UNSYNCEDLYRICS")
        #expect(Self.tags(.vorbis).canonicalName("bpm") == "bpm")
        #expect(Self.tags(.id3).canonicalName("My tag") == "My tag")
    }
}

/// A FLAC file's other tags written into its comments (PLAN.md §M46 ▸ Slice 14).
@Suite("FLAC other tags write")
struct FLACOtherTagsWriteTests {
    private typealias Fixture = SoundEditFixture

    @Test(
        "Changed, renamed, taken away and added: each in its place, every other entry byte for byte"
    )
    func edits() throws {
        let data = Fixture.mintedFLAC(
            [
                "TITLE=T",
                "ISRC=XX1",
                "PERFORMER=A",
                "performer=B",
                "BPM=120",
                "noequals",
                "LYRICS=a\nb"
            ],
            padding: 1024
        )
        var other = try Fixture.otherTags(data)
        #expect(other.rows.map(\.name) == ["ISRC", "PERFORMER", "performer", "BPM", "LYRICS"])
        other.setValue("XX2", at: 0)
        other.setValue("Ж", at: 2)
        other.setName("TEMPO", at: 3)
        other.setValue("a\nb\nc", at: 4)
        other.removeRow(at: 1)
        let row = other.addRow()
        other.setName("MOOD", at: row)
        other.setValue(" Calm ", at: row)
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), other: other, data)
        #expect(plan.edit.keepsLength, "the padding takes the difference")
        #expect(try Fixture.comments(saved) == [
            "TITLE=T", "ISRC=XX2", "performer=Ж", "TEMPO=120", "noequals", "LYRICS=a\nb\nc",
            "MOOD=Calm"
        ])
    }

    @Test("A field and another tag change in one save, and the first tag of a file with no comments")
    func together() throws {
        let data = Fixture.mintedFLAC(["title=T", "isrc=XX1"], padding: 1024)
        var other = try Fixture.otherTags(data)
        other.removeRow(at: 0)
        var edited = try Fixture.metadata(data)
        edited.title = "New"
        #expect(
            try Fixture.comments(Fixture.saved(edited, other: other, data).data) == ["title=New"]
        )

        let bare = Fixture.mintedFLAC(nil, padding: 1024)
        var first = try Fixture.otherTags(bare)
        first.addRow()
        first.setName("MOOD", at: 0)
        first.setValue("Calm", at: 0)
        #expect(
            try Fixture.comments(Fixture.saved(SoundMetadata(), other: first, bare).data) == [
                "MOOD=Calm"
            ]
        )
    }

    @Test(
        "A year listed beside the date changes apart from it, and leaves the list once it repeats it"
    )
    func besideField() throws {
        let data = Fixture.mintedFLAC(["DATE=2005", "YEAR=1999"], padding: 1024)
        var other = try Fixture.otherTags(data)
        #expect(other.original == [MediaTagEntry(name: "YEAR", value: "1999")])
        other.setValue("2001", at: 0)
        let metadata = try Fixture.metadata(data)
        let saved = try Fixture.saved(metadata, other: other, data).data
        #expect(try Fixture.comments(saved) == ["DATE=2005", "YEAR=2001"])
        other.setValue("2005", at: 0)
        let repeated = try Fixture.saved(metadata, other: other, data).data
        #expect(try Fixture.tags(repeated).other.isEmpty)

        // Clearing the date takes the year with it, so a year changed in the same save has no place.
        var cleared = metadata
        cleared.date = nil
        other.setValue("2001", at: 0)
        #expect(throws: SoundEditRefusal.unusualTagName) { try Fixture.plan(
            cleared,
            other: other,
            data
        ) }
        other.setValue("1999", at: 0)
        #expect(try Fixture.comments(Fixture.saved(cleared, other: other, data).data).isEmpty)
    }

    @Test("Nothing to write for an untouched table, and the list of another file is refused")
    func refusals() throws {
        let data = Fixture.mintedFLAC(["ISRC=XX1"], padding: 1024)
        let other = try Fixture.otherTags(data)
        let metadata = try Fixture.metadata(data)
        #expect(try Fixture.plan(metadata, other: other, data) == nil)

        var changed = other
        changed.setValue("XX2", at: 0)
        let another = Fixture.mintedFLAC(["ISRC=XX3"], padding: 1024)
        #expect(throws: SoundEditRefusal.unusualTag) { try Fixture.plan(
            metadata,
            other: changed,
            another
        ) }
        changed.setValue(String(repeating: "x", count: SoundTagLimits.textBytes + 1), at: 0)
        #expect(throws: SoundEditRefusal.textTooLong) { try Fixture.plan(
            metadata,
            other: changed,
            data
        ) }
        changed.setName("TITLE", at: 0)
        changed.setValue("x", at: 0)
        #expect(throws: SoundEditRefusal.unusualTagName) { try Fixture.plan(
            metadata,
            other: changed,
            data
        ) }
    }
}
