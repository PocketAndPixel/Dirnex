import Foundation
import Testing

@testable import DirnexCore

/// The items an edit of an M4A's tags writes (PLAN.md §M46 ▸ Slice 6): `udta`, `meta` and `ilst` made where
/// the file has none, an item cleared or changed in its place, and the refusals, a field kept where a film
/// keeps it among them.
@Suite("MP4 item write")
struct MP4ItemWriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = MP4TestWriter

    @Test("A file with no tags gets udta, an ISO meta with iTunes' handler, and ilst")
    func noTags() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let userData = try Fixture.box(["moov", "udta"], in: data)
        let moov = try Fixture.box(["moov"], in: data)
        var bytes = [UInt8](data)
        bytes.removeSubrange(userData.start..<userData.end)
        bytes.replaceSubrange(
            moov.start..<moov.start + 4,
            with: Writer.be32(moov.end - moov.start - (userData.end - userData.start))
        )
        let bare = Data(bytes)
        #expect(try Fixture.tags(bare).title == nil)

        let (saved, _) = try Fixture.saved(
            SoundMetadata(title: "T", trackNumber: 2, trackCount: 9),
            bare
        )
        #expect(try Fixture.items(saved) == ["©nam", "trkn"])
        let handler = try Fixture.box(["moov", "udta", "meta", "hdlr"], in: saved)
        #expect(saved[handler.start + 16..<handler.start + 20] == Data("mdir".utf8))
        let tags = try Fixture.tags(saved)
        #expect([tags.trackNumber, tags.trackCount] == [2, 9])
    }

    @Test(
        "A cleared field's item goes, a changed one stays in its place, and the cover byte for byte"
    )
    func clearAndAdd() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        var edited = try Fixture.metadata(data)
        edited.comment = nil
        edited.discNumber = 2
        let (saved, _) = try Fixture.saved(edited, data)
        #expect(
            try Fixture.items(saved) == [
                "©nam",
                "©ART",
                "aART",
                "©wrt",
                "©alb",
                "©day",
                "©gen",
                "cprt",
                "covr",
                "trkn",
                "disk"
            ]
        )
        let disk = try Fixture.box(["moov", "udta", "meta", "ilst", "disk"], in: saved)
        #expect(saved[disk.start + 24..<disk.end] == Data([0, 0, 0, 2, 0, 2]))
        #expect(try Fixture.tags(saved).comment == nil)
    }

    @Test("Refused: a number past 65 535, a count with no number, a fragmented file")
    func refusals() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        var edited = try Fixture.metadata(data)
        edited.trackNumber = 70000
        #expect(throws: SoundEditRefusal.numberTooLarge) { try Fixture.plan(edited, data) }
        edited.trackNumber = nil
        #expect(throws: SoundEditRefusal.countWithoutNumber) { try Fixture.plan(edited, data) }

        let fragmented = data + Data(
            Writer.box("moof", Writer.box("mfhd", [0, 0, 0, 0], Writer.be32(1)))
        )
        #expect(throws: SoundEditRefusal.unusualLayout) {
            try Fixture.plan(Fixture.retitled(fragmented, "New"), fragmented)
        }
    }

    @Test("A field the file also keeps where a film does is refused; a field it does not is written")
    func otherForms() throws {
        let data = try Fixture.bytes("lavf-tagged.m4a")
        let moov = try Fixture.box(["moov"], in: data)
        let name = "com.apple.quicktime.title"
        let keys = Writer.box(
            "keys",
            [0, 0, 0, 0],
            Writer.be32(1),
            Writer.be32(name.utf8.count + 8),
            Array("mdta".utf8),
            Array(name.utf8)
        )
        let item = Writer.be32(1) + Writer.box(
            "data",
            Writer.be32(1),
            Writer.be32(0),
            Array("Keyed".utf8)
        )
        let handler = Writer.box(
            "hdlr",
            [UInt8](repeating: 0, count: 8),
            Array("mdta".utf8),
            [UInt8](repeating: 0, count: 13)
        )
        let meta = Writer.box(
            "meta",
            handler,
            keys,
            Writer.box("ilst", Writer.be32(item.count + 4) + item)
        )
        let keyed = Fixture.inserting(meta, into: data, at: moov.end, growing: [moov])

        var edited = try Fixture.metadata(keyed)
        edited.title = "New"
        #expect(throws: SoundEditRefusal.unusualTag) { try Fixture.plan(edited, keyed) }
        edited = try Fixture.metadata(keyed)
        edited.album = "Another Album"
        #expect(try Fixture.tags(Fixture.saved(edited, keyed).data).album == "Another Album")

        let userData = try Fixture.box(["moov", "udta"], in: data)
        let atom = [0xA9] + Array("nam".utf8)
        let text = Writer.be32(16) + atom + Writer.be16(4) + Writer.be16(0) + Array("Old!".utf8)
        let old = Fixture.inserting(
            text,
            into: data,
            at: userData.start + 8,
            growing: [moov, userData]
        )
        #expect(throws: SoundEditRefusal.unusualTag) { try Fixture.plan(
            Fixture.retitled(old, "New"),
            old
        ) }
    }
}
