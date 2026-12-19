import Foundation
import Testing

@testable import DirnexCore

/// The tracks of an MP4 and a MOV as the core reads them (PLAN.md §M45 ▸ Slices 6 and 7).
///
/// The fixtures are `scripts/generate_mp4_fixtures.py`'s: one laid out as four films on Oleg's share are,
/// with every track enabled, none in a group and each name in its handler, and FFmpeg's own MP4 and MOV.
/// `MP4TestWriter` mints what neither writes.
@Suite("MP4 tracks")
struct MP4FileTests {
    static func url(_ name: String) throws -> URL {
        try #require(
            Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/MP4")
        )
    }

    static func fixture(_ name: String) throws -> MP4File {
        try MP4File(source: FileByteSource(url: try url(name)))
    }

    private func minted(_ track: MP4TestWriter.TextTrack, brand: String? = "isom") throws -> MP4Track {
        try #require(
            try MP4File(source: DataByteSource(MP4TestWriter.file(track, brand: brand))).tracks.first
        )
    }

    @Test("a film laid out as Oleg's are: names from the handlers, every track enabled, in no group")
    func ungrouped() throws {
        let file = try Self.fixture("ungrouped.mp4")
        #expect(file.tracks.map(\.id) == Array(1...8))
        #expect(file.tracks.map(\.kind) == [.picture] + Array(repeating: .sound, count: 3)
            + Array(repeating: .text, count: 4))
        #expect(file.tracks.map(\.format) == ["avc1"] + Array(repeating: "mp4a", count: 3)
            + Array(repeating: "tx3g", count: 4))
        #expect(
            file.tracks.map(\.name) == [
                nil,
                "Dub",
                "VO",
                "Original",
                "Forced",
                "full",
                "full",
                "SDH"
            ]
        )
        #expect(
            file.tracks.dropFirst().map(\.language) == [
                "rus",
                "rus",
                "eng",
                "rus",
                "rus",
                "eng",
                "eng"
            ]
        )
        #expect(file.tracks.allSatisfy { $0.isEnabled && $0.alternateGroup == 0 })
        #expect(file.subtitles.map(\.id) == [5, 6, 7, 8])
        #expect(file.subtitles.map(\.isForcedSubtitle) == [true, false, false, false])
        #expect(file.subtitles.map(\.isHearingImpairedSubtitle) == [false, false, false, true])
        #expect(file.subtitles.map(\.subtitleKind) == [.forced, .full, .full, .hearingImpaired])
        #expect(file.subtitles.map(\.isNamedFullSubtitle) == [false, true, true, false])
        #expect(file.subtitles.allSatisfy { !$0.isCommentarySubtitle })
        #expect(file.track(id: 4)?.name == "Original" && file.track(id: 9) == nil)
    }

    @Test(
        "FFmpeg's own: groups, a title, the forced role, no name from its handlers, and no chapter list"
    )
    func grouped() throws {
        let file = try Self.fixture("lavf-grouped.mp4")
        #expect(file.tracks.map(\.id) == Array(1...6), "track 7 is the chapters'")
        #expect(file.tracks.map(\.alternateGroup) == [0, 1, 1, 3, 3, 3])
        #expect(file.tracks.map(\.isEnabled) == [true, true, false, true, false, false])
        #expect(file.tracks.map(\.name) == [nil, nil, nil, "Full", nil, nil])
        #expect(file.subtitles.map(\.isForced) == [false, false, true])
        #expect(file.subtitles.map(\.isForcedSubtitle) == [false, false, true])
        #expect(file.subtitles.map(\.isDefault) == [true, false, false])
    }

    @Test("a MOV's Macintosh languages are named, and its counted handler names are read")
    func quickTime() throws {
        let file = try Self.fixture("lavf-text.mov")
        #expect(file.tracks.map(\.language) == [nil, "en", "ru", "en", "ru", "ru"], "0x7FFF is none")
        #expect(file.subtitles.map(\.id) == [4, 5, 6])
        #expect(file.subtitles.map(\.format) == ["text", "text", "text"])
        #expect(file.subtitles.map(\.language) == ["en", "ru", "ru"])
        #expect(file.subtitles.map(\.name) == ["Full", nil, nil])
        // A count before the name, which could otherwise only be a control character.
        var track = MP4TestWriter.TextTrack(
            samples: [(MP4TestWriter.sample("One"), 1000)],
            chunks: [1]
        )
        track.handlerName = [6] + Array("Signs.".utf8)
        #expect(try minted(track).name == "Signs.")
        track.handlerName = [15] + Array("Core Media Text".utf8)
        #expect(try minted(track).name == nil)
        track.handlerName = []
        #expect(try minted(track).name == nil)
    }

    @Test(
        "64-bit headers, an extended language, the display flag for forced, and a language of none"
    )
    func longHeaders() throws {
        var track = MP4TestWriter.TextTrack(
            samples: [(MP4TestWriter.sample("One"), 1000)],
            chunks: [1]
        )
        track.isLong = true
        track.id = 77
        track.extendedLanguage = "pt-BR"
        track.displayFlags = 0x8000_0000
        let long = try minted(track)
        #expect(long.id == 77 && long.alternateGroup == 5 && long.isEnabled)
        #expect(long.language == "pt-BR")
        #expect(long.isForced && long.isShowableSubtitle)
        track.isLong = false
        track.extendedLanguage = nil
        // Some samples forced, which is not the track.
        track.displayFlags = 0x4000_0000
        let short = try minted(track)
        #expect(
            short.id == 77 && short.alternateGroup == 5 && short.language == "rus" && !short.isForced
        )
        for code in [0, 32, 0x3FF, 0x7FFF, 0x400] {
            track.language = code
            #expect(try minted(track).language == nil, "code \(code)")
        }
        track.language = 0x55C4
        #expect(try minted(track).language == "und")
    }

    @Test(
        "A Macintosh language number is named in a QuickTime movie alone, as AVFoundation names it"
    )
    func macintoshLanguages() throws {
        var track = MP4TestWriter.TextTrack(
            samples: [(MP4TestWriter.sample("One"), 1000)],
            chunks: [1]
        )
        let named = [0: "en", 2: "de", 19: "zh-Hant", 32: "ru", 33: "zh-Hans", 151: "nn"]
        for (code, tag) in named {
            track.language = code
            #expect(try minted(track, brand: "qt  ").language == tag, "code \(code)")
        }
        for code in [95, 127, 152, 0x3FF, 0x7FFF] {
            track.language = code
            #expect(try minted(track, brand: "qt  ").language == nil, "no language has \(code)")
        }
        track.language = 32
        #expect(try minted(track, brand: nil).language == "ru", "an old movie has no ftyp")
        for brand in ["isom", "mp41", "mp42"] {
            track.language = 0
            #expect(
                try minted(track, brand: brand).language == nil,
                "an MP4's 0 is a field left unset"
            )
        }
        track.language = 0x4AB3
        #expect(
            try minted(track, brand: "qt  ").language == "rus",
            "a movie may pack the letters too"
        )
        track.language = 0
        track.extendedLanguage = "en-GB"
        #expect(try minted(track, brand: "qt  ").language == "en-GB", "elng comes first")
    }

    @Test("a sound's channels are read where its description counts more than two")
    func channels() throws {
        var film = try Data(contentsOf: Self.url("ungrouped.mp4"))
        let plain = try MP4File(source: DataByteSource(film))
        #expect(plain.tracks.map(\.channels) == Array(repeating: nil, count: 8))
        // Each sound's version and count, 12 and 20 bytes past its description's type.
        var at = film.startIndex
        for (version, count) in [(UInt8(0), UInt8(8)), (1, 6), (2, 3)] {
            let type = try #require(film.range(of: Data("mp4a".utf8), in: at..<film.endIndex))
            film[type.lowerBound + 13] = version
            film[type.lowerBound + 21] = count
            at = type.upperBound
        }
        let file = try MP4File(source: DataByteSource(film))
        #expect(file.tracks.map(\.channels) == [nil, 8, 6, nil, nil, nil, nil, nil])
    }

    @Test("a commentary's subtitles are told by their name, as no flag says so")
    func commentary() throws {
        var track = MP4TestWriter.TextTrack()
        #expect(try !minted(track).isCommentarySubtitle)
        track.handlerName = Array("Director's commentary".utf8) + [0]
        #expect(try minted(track).isCommentarySubtitle)
    }

    @Test("only timed text with lines is a subtitle the core reads")
    func showable() throws {
        var track = MP4TestWriter.TextTrack(
            samples: [(MP4TestWriter.sample("One"), 1000)],
            chunks: [1]
        )
        #expect(try minted(track).isShowableSubtitle)
        track.format = "wvtt"
        #expect(try !minted(track).isShowableSubtitle)
        track.format = "tx3g"
        track.handlerType = "meta"
        #expect(try !minted(track).isShowableSubtitle)
        track.handlerType = "sbtl"
        track.samples = []
        track.chunks = []
        #expect(try !minted(track).isShowableSubtitle, "a fragmented file's track, or an empty one")
    }

    @Test("opening reads headers and the text's tables, and nothing of the media")
    func readsLittle() throws {
        let url = try Self.url("ungrouped.mp4")
        let source = CountingByteSource(try FileByteSource(url: url))
        var reader = MP4BoxReader(source: try FileByteSource(url: url))
        let top = try reader.boxes(in: 0..<source.length)
        #expect(top.map(\.type) == ["ftyp", "free", "mdat", "moov"])
        let media = try #require(top.first { $0.type == "mdat" }).body
        _ = try MP4File(source: source)
        // A window around a header may run into the media. The films on Oleg's share opened in 120 to 224
        // reads, 0.5 to 1.1 MB of 24 to 31 GB.
        #expect(source.reads.allSatisfy { !$0.overlaps(media.lowerBound + 4096..<media.upperBound) })
        #expect(source.reads.allSatisfy { $0.upperBound - $0.lowerBound <= 4096 })
        #expect(source.reads.count <= 20, "\(source.reads.count) reads")
    }

    @Test("a file with no movie header is refused, and a broken box ends the walk")
    func refusals() throws {
        for data in [
            Data(),
            Data("not an MP4 at all".utf8),
            Data(MP4TestWriter.box("ftyp", [1, 2, 3, 4]))
        ] {
            #expect(throws: MP4Error.noMovie) { try MP4File(source: DataByteSource(data)) }
        }
        let whole = try Data(contentsOf: try Self.url("ungrouped.mp4"))
        for length in stride(from: whole.count - 1, to: whole.count - 12000, by: -97) {
            // Cut anywhere in the header, it reads what is there or says there is none.
            _ = try? MP4File(source: DataByteSource(whole.prefix(length)))
        }
        // A size of zero runs to the end of its parent, and one below a header's is the end of a list.
        var reader = MP4BoxReader(source: DataByteSource(Data(
            MP4TestWriter.box("one ", [1]) + [0, 0, 0, 0] + Array("rest".utf8) + [1, 2, 3]
        )))
        #expect(try reader.boxes(in: 0..<20).map(\.type) == ["one ", "rest"])
        #expect(try reader.boxes(in: 0..<20).last?.body == 17..<20)
        var ended = MP4BoxReader(source: DataByteSource(Data(
            MP4TestWriter.box("one ") + [0, 0, 0, 4] + Array("badd".utf8) + MP4TestWriter.box("two ")
        )))
        #expect(try ended.boxes(in: 0..<24).map(\.type) == ["one "])
    }
}
