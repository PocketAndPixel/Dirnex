import Foundation
import Testing

@testable import DirnexCore

/// A film's title edited in every form the reader takes one from (PLAN.md §M46 ▸ Slice 7), and where a
/// `moov` that changed its size goes: in its own bytes with a `free` box taking the difference, at the end,
/// or moved there from the front.
@Suite("MP4 film title")
struct MP4FilmTitleTests {
    private typealias Film = MP4FilmFixture
    private typealias Sound = SoundEditFixture
    private typealias Writer = MP4TestWriter

    // MARK: - Placing

    @Test("A moov first takes the difference from the free box after it, or leaves a larger one")
    func freeAfter() throws {
        let data = try Film.bytes("lavf-hevc-hdr.mp4")
        #expect(try Film.metadata(data).title == "Test Pattern")
        #expect(Film.layout(data) == ["ftyp", "moov", "free", "mdat"])

        let (filled, plan) = try Film.saved(Film.retitled(data, "Test Pattern 1234567"), data)
        #expect(plan.placement == .inPlace)
        #expect(filled.count == data.count)
        #expect(
            Film.layout(filled) == ["ftyp", "moov", "mdat"],
            "eight bytes more took the whole free box"
        )
        #expect(try Film.metadata(filled).title == "Test Pattern 1234567")

        let (shorter, _) = try Film.saved(Film.retitled(data, "Test"), data)
        #expect(Film.layout(shorter) == ["ftyp", "moov", "free", "mdat"])
        #expect(
            try Sound.box(["free"], in: shorter).end - Sound.box(["free"], in: shorter).start == 16
        )
        #expect(shorter.count == data.count)
    }

    @Test("A moov first with no room is moved to the end, its old bytes a free box of their size")
    func moved() throws {
        let data = try Film.bytes("lavf-hevc-hdr.mp4")
        // Nine bytes more: the free box after `moov` holds eight.
        let (saved, plan) = try Film.saved(Film.retitled(data, "Test Pattern, Longer!"), data)
        #expect(plan.placement == .moved)
        #expect(
            plan.edit.patches == [
                FilePatch(offset: 36, original: Data("moov".utf8), replacement: Data("free".utf8))
            ]
        )
        #expect(plan.edit.offset == UInt64(data.count) && plan.edit.old.isEmpty)
        #expect(Film.layout(saved) == ["ftyp", "free", "free", "mdat", "moov"])
        #expect(saved.prefix(data.count) == data.prefix(36) + Data("free".utf8) + data.dropFirst(40))
        #expect(try Film.metadata(saved).title == "Test Pattern, Longer!")

        // Edited again, it is last, and is written where it is.
        let (again, next) = try Film.saved(Film.retitled(saved, "Short"), saved)
        #expect(next.placement == .atEnd)
        #expect(Film.layout(again) == ["ftyp", "free", "free", "mdat", "moov"])
    }

    @Test("A shrunk moov first with nothing free after it leaves a free box behind it")
    func paddedWhereItLies() throws {
        var bytes = try [UInt8](Film.bytes("lavf-hevc-hdr.mp4"))
        // The free box after `moov` made something else, so it cannot take the difference.
        bytes.replaceSubrange(2048..<2052, with: Array("junk".utf8))
        let data = Data(bytes)
        let (saved, plan) = try Film.saved(Film.retitled(data, "Test"), data)
        #expect(plan.placement == .inPlace)
        #expect(Film.layout(saved) == ["ftyp", "moov", "free", "junk", "mdat"])
        #expect(try Film.saved(Film.retitled(data, "Test Pattern 2"), data).plan.placement == .moved)
    }

    @Test(
        "A free box inside moov takes the difference, and a shift past the journal's limit is one stretch"
    )
    func freeInside() throws {
        let data = try Film.bytes("lavf-hevc-hdr.mp4")
        // 300 KiB of bytes that differ when shifted, before `udta`, and room inside `udta`.
        let filler = Writer.box(
            "Xjnk",
            (0..<300 * 1024).map { UInt8(truncatingIfNeeded: $0 &* 2_654_435_761 >> 13) }
        )
        let userData = try Sound.box(["moov", "udta"], in: data)
        var minted = Sound.inserting(
            Writer.box("free", [UInt8](repeating: 0, count: 56)),
            into: data,
            at: userData.end,
            growing: [try Sound.box(["moov"], in: data), userData]
        )
        minted = Sound.inserting(
            filler,
            into: minted,
            at: userData.start,
            growing: [try Sound.box(["moov"], in: minted)]
        )
        let edited = try Film.edited(minted, track: 1) { $0.name = "Main" }
        let (saved, plan) = try Film.saved(edited, minted)
        #expect(plan.placement == .inPlace)
        #expect(saved.count == minted.count)
        #expect(plan.edit.hasStretch && plan.edit.patches.isEmpty)
        #expect(plan.edit.old.count == plan.edit.new.count)
        #expect(plan.edit.old.count > MP4FilmEdit.journalLimit)
        let room = try Sound.box(["moov", "udta"], in: saved)
        #expect(Sound.boxes(saved, room.start + 8..<room.end).map(\.type) == ["meta", "free"])
    }

    // MARK: - Forms

    @Test("A MOV with no title gets an old text atom, and an MP4 iTunes' item")
    func added() throws {
        let movie = try Film.bytes("lavf-text.mov")
        let (titled, _) = try Film.saved(Film.retitled(movie, "Фильм"), movie)
        let atom = try Sound.box(["moov", "udta", "©nam"], in: titled)
        let text = Array("Фильм".utf8)
        #expect(
            Array(titled[atom.start + 8..<atom.end]) == Writer.be16(text.count) + Writer.be16(0x55C4) + text
        )
        #expect(try Film.metadata(titled).title == "Фильм")

        let film = try Film.bytes("ungrouped.mp4")
        let (named, _) = try Film.saved(Film.retitled(film, "Film"), film)
        #expect(try Sound.items(named) == ["©nam"])
        #expect(try Film.metadata(named).title == "Film")
    }

    @Test(
        "An old text atom keeps its Macintosh language where Mac OS Roman spells the title, and UTF-8 otherwise"
    )
    func oldText() throws {
        let movie = try Film.bytes("lavf-text.mov")
        let userData = try Sound.box(["moov", "udta"], in: movie)
        let moov = try Sound.box(["moov"], in: movie)
        // `©` is one byte in a box's type, which `MP4Edit.box` writes and the test writer's UTF-8 does not.
        let atom = MP4Edit.box("©nam", Writer.be16(3) + Writer.be16(0) + Array("Old".utf8)).bytes
        let data = Sound.inserting(atom, into: movie, at: userData.end, growing: [moov, userData])
        #expect(try Film.metadata(data).title == "Old")

        let (roman, _) = try Film.saved(Film.retitled(data, "Café"), data)
        let written = try Sound.box(["moov", "udta", "©nam"], in: roman)
        #expect(
            Array(roman[written.start + 8..<written.end]) == Writer.be16(4) + Writer.be16(0) + [
                0x43,
                0x61,
                0x66,
                0x8E
            ]
        )
        #expect(try Film.metadata(roman).title == "Café")

        let (unicode, _) = try Film.saved(Film.retitled(data, "Фильм"), data)
        let other = try Sound.box(["moov", "udta", "©nam"], in: unicode)
        #expect(unicode[other.start + 10..<other.start + 12] == Data([0x55, 0xC4]))
        #expect(try Film.metadata(unicode).title == "Фильм")
    }

    @Test(
        "Every form takes the title, keyed items included, and clearing it takes it from all of them"
    )
    func everyForm() throws {
        let film = try Film.bytes("ungrouped.mp4")
        let keyed = Film.keyedMeta([
            (key: "com.apple.quicktime.make", value: "Apple"),
            (key: MP4Edit.titleKey, value: "Keyed")
        ])
        var data = try Film.appendingToMovie(keyed, film)
        let list = try Sound.box(["moov", "udta", "meta", "ilst"], in: data)
        let item = MP4Edit.box(
            "©nam",
            Writer.box("data", Writer.be32(1), Writer.be32(0), Array("Items".utf8))
        ).bytes
        data = Sound.inserting(item, into: data, at: list.end, growing: [
            try Sound.box(["moov"], in: data), try Sound.box(["moov", "udta"], in: data),
            try Sound.box(["moov", "udta", "meta"], in: data), list
        ])
        let before = try Film.file(data).tags
        #expect(before.title == "Items; Keyed")
        #expect(before.other.map(\.name) == ["com.apple.quicktime.make"])

        let (saved, plan) = try Film.saved(Film.retitled(data, "Новое"), data)
        #expect(plan.placement == .atEnd)
        #expect(try Film.file(saved).tags.title == "Новое")
        #expect(try Film.file(saved).tags.other == before.other)

        let (cleared, _) = try Film.saved(Film.retitled(data, nil), data)
        #expect(try Film.file(cleared).tags.title == nil)
        #expect(try Film.file(cleared).tags.other == before.other)
    }

    @Test("Keyed items with no title take it as a new key")
    func newKey() throws {
        let film = try Film.bytes("ungrouped.mp4")
        let data = try Film.appendingToMovie(
            Film.keyedMeta([(key: "com.apple.quicktime.make", value: "Apple")]),
            film
        )
        let (saved, _) = try Film.saved(Film.retitled(data, "Clip"), data)
        #expect(try Film.file(saved).tags.title == "Clip")
        #expect(try Sound.items(saved).isEmpty, "not iTunes' items")
        let movie = try Sound.box(["moov"], in: saved)
        let meta = try #require(
            Sound.boxes(saved, movie.start + 8..<movie.end).last { $0.type == "meta" }
        )
        let keys = try #require(
            Sound.boxes(saved, meta.start + 8..<meta.end).first { $0.type == "keys" }
        )
        #expect(
            MP4Metadata.keys(saved[keys.start + 8..<keys.end]) == [
                "com.apple.quicktime.make",
                MP4Edit.titleKey
            ]
        )
    }
}
