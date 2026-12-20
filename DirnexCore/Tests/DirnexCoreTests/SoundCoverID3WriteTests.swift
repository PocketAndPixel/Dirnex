import Foundation
import Testing

@testable import DirnexCore

/// A song's cover written into an ID3 `APIC` frame (PLAN.md §M46 ▸ Slice 10), planned in memory and read
/// back by the core's reader: where the first picture frame was, in the tag's own version, and the rest of
/// the tag as it was.
@Suite("Sound cover write, ID3")
struct SoundCoverID3WriteTests {
    private typealias Fixture = SoundEditFixture
    private typealias Writer = SoundTestWriter

    @Test(
        "MP3: LAME's picture of type 0 replaced in its frame's place, a front cover named image/png"
    )
    func mp3Replaced() throws {
        let data = try Fixture.bytes("lame-vbr.mp3")
        let png = try Fixture.png()
        let (saved, _) = try Fixture.saved(Fixture.metadata(data), cover: .set(png), data)
        let old = Fixture.id3Frames(data)
        let frames = Fixture.id3Frames(saved)
        #expect(frames.map(\.id) == old.map(\.id))
        #expect(frames.last?.id == "APIC")
        #expect(
            frames.last.map { [UInt8]($0.body) } == Fixture.apic(
                type: 3,
                mime: "image/png",
                png.data
            )
        )
        #expect(
            frames.dropLast().map(\.body) == old.dropLast().map(\.body),
            "every other frame as it was"
        )
        let tags = try Fixture.tags(saved)
        #expect(tags.pictures.map(\.type) == [3] && tags.pictures.map(\.mimeType) == ["image/png"])
        #expect(try Fixture.pictures(saved) == [png.data])

        let (removed, _) = try Fixture.saved(Fixture.metadata(data), cover: .remove, data)
        #expect(Fixture.id3Frames(removed).map(\.id) == old.dropLast().map(\.id))
        #expect(try Fixture.tags(removed).pictures.isEmpty)
    }

    @Test("MP3: FFmpeg's 2.4 tag gets the cover after its frames, its size in seven-bit bytes")
    func mp3Added24() throws {
        let data = try Fixture.bytes("lavf-cbr.mp3")
        #expect(data[3] == 4)
        let jpeg = try Fixture.jpeg()
        let (saved, _) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        let frames = Fixture.id3Frames(saved)
        #expect(frames.map(\.id) == Fixture.id3Frames(data).map(\.id) + ["APIC"])
        #expect(
            frames.last.map { [UInt8]($0.body) } == Fixture.apic(
                type: 3,
                mime: "image/jpeg",
                jpeg.data
            )
        )
        #expect(try Fixture.pictures(saved) == [jpeg.data])
        #expect(SoundMetadata(try Fixture.tags(saved)) == SoundMetadata(try Fixture.tags(data)))
    }

    @Test("MP3: the new cover before a back cover, the old front one taken from after the title")
    func mp3Order() throws {
        let png = try Fixture.png()
        let jpeg = try Fixture.jpeg()
        let backBytes = Fixture.mintedPNG(width: 10, height: 10, colorType: 2)
        let tag = Writer.tag(
            version: 3,
            Writer.frame("APIC", Fixture.apic(type: 4, mime: "image/png", backBytes))
                + Writer.frame("TIT2", Writer.latin1("A"))
                + Writer.frame("APIC", Fixture.apic(type: 3, mime: "image/png", png.data))
                + [UInt8](repeating: 0, count: 4096)
        )
        let data = Fixture.mp3(tag)
        let (saved, plan) = try Fixture.saved(Fixture.metadata(data), cover: .set(jpeg), data)
        #expect(plan.edit.keepsLength)
        let frames = Fixture.id3Frames(saved)
        #expect(frames.map(\.id) == ["APIC", "APIC", "TIT2"])
        #expect([UInt8](frames[0].body) == Fixture.apic(type: 3, mime: "image/jpeg", jpeg.data))
        #expect([UInt8](frames[1].body) == Fixture.apic(type: 4, mime: "image/png", backBytes))
        #expect(try Fixture.pictures(saved) == [jpeg.data, backBytes])

        let (removed, _) = try Fixture.saved(Fixture.metadata(data), cover: .remove, data)
        #expect(Fixture.id3Frames(removed).map(\.id) == ["APIC", "TIT2"])
        #expect(try Fixture.tags(removed).pictures.map(\.type) == [4])
    }

    @Test("MP3 with ID3v1 alone: a new 2.3 tag holding every field it shows, then the cover")
    func mp3NewTag() throws {
        let data = Fixture.mp3(
            nil,
            v1: Writer.id3v1(title: "Old Title", album: "Old Album", track: 3)
        )
        let jpeg = try Fixture.jpeg()
        let before = try Fixture.metadata(data)
        let (saved, _) = try Fixture.saved(before, cover: .set(jpeg), data)
        #expect(saved[3] == 3)
        #expect(Fixture.id3Frames(saved).map(\.id) == ["TIT2", "TALB", "TRCK", "TYER", "APIC"])
        #expect(SoundMetadata(try Fixture.tags(saved)) == before)
        #expect(try Fixture.pictures(saved) == [jpeg.data])
        #expect(try Fixture.id3v1Tag(saved).title == "Old Title")
    }
}
