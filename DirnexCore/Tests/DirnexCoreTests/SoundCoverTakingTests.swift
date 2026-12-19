import Foundation
import Testing

@testable import DirnexCore

/// A picture offered as a song's cover in Get Info (PLAN.md §M46 ▸ Slice 10): taken from a file or from
/// bytes, or refused with the reason the tab names.
@Suite("Sound cover taking")
struct SoundCoverTakingTests {
    private typealias Fixture = SoundEditFixture

    @Test("A JPEG or a PNG file is taken as it is, through a link too")
    func files() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let png = try Fixture.png()
        let jpeg = try Fixture.jpeg()
        try png.data.write(to: URL(fileURLWithPath: tree.path("front.png")))
        try jpeg.data.write(to: URL(fileURLWithPath: tree.path("cover.jpg")))
        try FileManager.default.createSymbolicLink(
            atPath: tree.path("folder.jpg"),
            withDestinationPath: "cover.jpg"
        )

        #expect(SoundCover.taking(fileAt: tree.path("front.png")) == .success(png))
        #expect(SoundCover.taking(fileAt: tree.path("cover.jpg")) == .success(jpeg))
        #expect(SoundCover.taking(fileAt: tree.path("folder.jpg")) == .success(jpeg))
    }

    @Test(
        "Refused: a file too large before it is read, one that is not a picture, a folder, nothing"
    )
    func refusedFiles() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        // A film dropped by mistake: one byte over the limit, and no one may read it, so a refusal for its
        // size says the size was told first.
        let huge = tree.path("film.mkv")
        #expect(FileManager.default.createFile(atPath: huge, contents: nil))
        #expect(truncate(huge, off_t(SoundCover.limit + 1)) == 0)
        #expect(chmod(huge, 0) == 0)
        try Data("not a picture".utf8).write(to: URL(fileURLWithPath: tree.path("notes.txt")))
        try tree.makeDir("Scans")

        #expect(SoundCover.taking(fileAt: huge) == .failure(.tooLarge))
        #expect(SoundCover.taking(fileAt: tree.path("notes.txt")) == .failure(.notPicture))
        #expect(SoundCover.taking(fileAt: tree.path("Scans")) == .failure(.unreadable))
        #expect(SoundCover.taking(fileAt: tree.path("missing.jpg")) == .failure(.unreadable))

        // The limit itself is taken: a PNG padded to exactly it.
        var padded = try Fixture.png().data
        padded += Data(count: SoundCover.limit - padded.count)
        let atLimit = tree.path("padded.png")
        try padded.write(to: URL(fileURLWithPath: atLimit))
        #expect(try SoundCover.taking(fileAt: atLimit).get().data.count == SoundCover.limit)
    }

    @Test("Bytes pasted: a picture taken, one too large, one that is not a JPEG or a PNG")
    func bytes() throws {
        let png = try Fixture.png()
        #expect(SoundCover.taking(png.data) == .success(png))
        #expect(SoundCover.taking(png.data + Data(count: SoundCover.limit)) == .failure(.tooLarge))
        let gif = Data("GIF89a".utf8) + Data([1, 0, 1, 0, 0, 0, 0, 0x3B])
        #expect(SoundCover.taking(gif) == .failure(.notPicture))
        #expect(SoundCover.taking(Data()) == .failure(.notPicture))
    }
}
