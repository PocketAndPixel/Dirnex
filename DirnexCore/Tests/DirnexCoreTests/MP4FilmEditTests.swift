import Foundation
import Testing

@testable import DirnexCore

/// A film's metadata edited in its MP4 or MOV (PLAN.md §M46 ▸ Slice 7): each track's enabled flag, language
/// and name where the file keeps them, and where the new `moov` goes, planned and read back in memory.
@Suite("MP4 film edit")
struct MP4FilmEditTests {
    private typealias Film = MP4FilmFixture
    private typealias Writer = MP4TestWriter

    // MARK: - Enabled

    @Test("A track enabled or not is one bit of its header, patched where it lies")
    func enabled() throws {
        let data = try Film.bytes("ungrouped.mp4")
        let edited = try Film.edited(data, track: 2) { $0.isEnabled = false }
        let (saved, plan) = try Film.saved(edited, data)
        #expect(plan.placement == .inPlace)
        #expect(!plan.edit.hasStretch)
        #expect(plan.edit.patches.map(\.replacement.count) == [1])
        #expect(saved.count == data.count)
        #expect(try Film.metadata(saved).track(id: 2)?.isEnabled == false)
        #expect(try Film.metadata(saved).track(id: 3)?.isEnabled == true)
    }

    // MARK: - Names

    @Test("A name kept in the handler is written there as a C string; a last moov grows the file")
    func handlerName() throws {
        let data = try Film.bytes("ungrouped.mp4")
        let edited = try Film.edited(data, track: 2) { $0.name = "Дубляж" }
        let (saved, plan) = try Film.saved(edited, data)
        #expect(plan.placement == .atEnd)
        #expect(plan.edit.offset > 124_518, "the stretch starts where the header first differs")
        #expect(saved.count == data.count + "Дубляж".utf8.count - 3)
        let handler = try #require(try Film.trackBox(["mdia", "hdlr"], track: 2, in: saved))
        #expect(Array(handler.suffix("Дубляж".utf8.count + 1)) == Array("Дубляж".utf8) + [0])
        #expect(try Film.metadata(saved).track(id: 2)?.name == "Дубляж")
        #expect(try Film.metadata(saved).track(id: 3)?.name == "VO")
    }

    @Test("A counted handler name stays counted, and one past 255 bytes is refused")
    func countedHandlerName() throws {
        var track = Writer.TextTrack()
        track.handlerName = [3] + Array("SDH".utf8)
        track.samples = [(Writer.sample("Line"), 1000)]
        track.chunks = [1]
        let data = Writer.file(track)
        #expect(try Film.metadata(data).track(id: 2)?.name == "SDH")
        let edited = try Film.edited(data, track: 2) { $0.name = "Forced subtitles" }
        let (saved, _) = try Film.saved(edited, data)
        let handler = try #require(try Film.trackBox(["mdia", "hdlr"], track: 2, in: saved))
        #expect(Array(handler.suffix(17)) == [16] + Array("Forced subtitles".utf8))

        let long = try Film.edited(data, track: 2) { $0.name = String(repeating: "n", count: 256) }
        #expect(throws: MP4FilmEditRefusal.textTooLong) { try Film.plan(long, data) }
    }

    @Test("A shorter name in a C string keeps the handler's length, so nothing moves")
    func shorterHandlerName() throws {
        let data = try Film.bytes("ungrouped.mp4")
        let edited = try Film.edited(data, track: 4) { $0.name = "Dub" }
        let (saved, plan) = try Film.saved(edited, data)
        #expect(plan.placement == .inPlace && !plan.edit.hasStretch)
        #expect(saved.count == data.count)
        let handler = try #require(try Film.trackBox(["mdia", "hdlr"], track: 4, in: saved))
        #expect(
            Array(handler.dropFirst(MP4Edit.handlerNameOffset)) == Array("Dub".utf8) + [
                0,
                0,
                0,
                0,
                0,
                0
            ]
        )
        #expect(try Film.metadata(saved).track(id: 4)?.name == "Dub")
    }

    @Test(
        "A track showing no name, or given a name a muxer gives every track, gets its own udta/name"
    )
    func ownName() throws {
        let data = try Film.bytes("ungrouped.mp4")
        #expect(try Film.metadata(data).track(id: 1)?.name == nil, "VideoHandler is the muxer's")
        let named = try Film.edited(data, track: 1) { $0.name = "Main" }
        let (saved, _) = try Film.saved(named, data)
        #expect(try Film.trackBox(["udta", "name"], track: 1, in: saved) == Data("Main".utf8))
        #expect(
            try Film.trackBox(["mdia", "hdlr"], track: 1, in: saved)?.suffix(13) == Data(
                "VideoHandler".utf8
            ) + [0]
        )

        let handlerLike = try Film.edited(data, track: 2) { $0.name = "Dub Handler" }
        let (again, _) = try Film.saved(handlerLike, data)
        #expect(try Film.trackBox(["udta", "name"], track: 2, in: again) == Data("Dub Handler".utf8))
        #expect(try Film.metadata(again).track(id: 2)?.name == "Dub Handler")
    }

    @Test("A name the track keeps itself is replaced there, and cleared along with its handler's")
    func clearedName() throws {
        let data = try Film.bytes("lavf-grouped.mp4")
        #expect(try Film.metadata(data).track(id: 4)?.name == "Full")
        let renamed = try Film.edited(data, track: 4) { $0.name = "Full subtitles" }
        let (saved, _) = try Film.saved(renamed, data)
        #expect(
            try Film.trackBox(["udta", "name"], track: 4, in: saved) == Data("Full subtitles".utf8)
        )

        let cleared = try Film.edited(data, track: 4) { $0.name = "" }
        let (bare, _) = try Film.saved(cleared, data)
        #expect(try Film.metadata(bare).track(id: 4)?.name == nil)
        #expect(try Film.trackBox(["udta", "name"], track: 4, in: bare) == nil)

        let dubbed = try Film.bytes("ungrouped.mp4")
        let unnamed = try Film.edited(dubbed, track: 2) { $0.name = nil }
        let (plain, _) = try Film.saved(unnamed, dubbed)
        #expect(try Film.metadata(plain).track(id: 2)?.name == nil)
        let handler = try #require(try Film.trackBox(["mdia", "hdlr"], track: 2, in: plain))
        #expect(
            handler.dropFirst(MP4Edit.handlerNameOffset).allSatisfy { $0 == 0 },
            "an empty C string"
        )
        #expect(plain.count == dubbed.count, "as long as the name it replaced")
    }

    // MARK: - Languages

    @Test(
        "A language goes into mdhd's three letters, and into elng only where they cannot say it all"
    )
    func languages() throws {
        let data = try Film.bytes("ungrouped.mp4")
        let german = try Film.edited(data, track: 2) { $0.language = "de" }
        let (saved, plan) = try Film.saved(german, data)
        #expect(plan.edit.patches.count == 1 && !plan.edit.hasStretch, "two bytes, in place")
        #expect(try Film.packedLanguage(track: 2, in: saved) == Int(MP4Edit.packedLanguage("de")))
        #expect(try Film.file(saved).track(id: 2)?.language == "deu", "the terminology code")
        #expect(try Film.trackBox(["mdia", "elng"], track: 2, in: saved) == nil)

        let canadian = try Film.edited(data, track: 2) { $0.language = "fr-ca" }
        let (french, _) = try Film.saved(canadian, data)
        #expect(try Film.file(french).track(id: 2)?.language == "fr-CA")
        #expect(try Film.packedLanguage(track: 2, in: french) == Int(MP4Edit.packedLanguage("fra")))
        #expect(
            try Film.trackBox(["mdia", "elng"], track: 2, in: french) == Data([0, 0, 0, 0]) + Data(
                "fr-CA".utf8
            ) + [0]
        )

        let emptied = try Film.edited(data, track: 2) { $0.language = "" }
        let (undetermined, _) = try Film.saved(emptied, data)
        #expect(try Film.metadata(undetermined).track(id: 2)?.language == "und")
    }

    @Test(
        "An elng the track has is written again, and a Macintosh number is kept until the language changes"
    )
    func extendedAndMacintosh() throws {
        var track = Writer.TextTrack()
        track.extendedLanguage = "en-GB"
        track.samples = [(Writer.sample("Line"), 1000)]
        track.chunks = [1]
        let data = Writer.file(track)
        let english = try Film.edited(data, track: 2) { $0.language = "en" }
        let (saved, _) = try Film.saved(english, data)
        #expect(
            try Film.trackBox(["mdia", "elng"], track: 2, in: saved) == Data([0, 0, 0, 0]) + Data(
                "en".utf8
            ) + Data(count: 4),
            "a shorter tag keeps the box's length"
        )
        #expect(saved.count == data.count)
        #expect(try Film.packedLanguage(track: 2, in: saved) == Int(MP4Edit.packedLanguage("eng")))

        var odd = Writer.TextTrack()
        odd.extendedLanguage = "zh_CN"
        odd.samples = track.samples
        odd.chunks = [1]
        let underscored = Writer.file(odd)
        let toggled = try Film.edited(underscored, track: 2) { $0.isEnabled = false }
        #expect(
            try Film.saved(toggled, underscored).plan.edit.patches.count == 1,
            "the file's own odd tag is no bar"
        )

        let movie = try Film.bytes("lavf-text.mov")
        #expect(try Film.metadata(movie).track(id: 2)?.language == "en", "Macintosh 0")
        #expect(try Film.plan(Film.metadata(movie), movie) == nil, "as read, it is the file's own")
        let russian = try Film.edited(movie, track: 2) { $0.language = "ru" }
        let (typed, _) = try Film.saved(russian, movie)
        #expect(try Film.metadata(typed).track(id: 2)?.language == "ru")
        #expect(try Film.packedLanguage(track: 2, in: typed) == Int(MP4Edit.packedLanguage("rus")))
        #expect(try Film.packedLanguage(track: 4, in: typed) == 0, "the others keep their numbers")
        let emptied = try Film.edited(movie, track: 4) { $0.language = nil }
        #expect(try Film.metadata(Film.saved(emptied, movie).0).track(id: 4)?.language == "und")

        var unset = Writer.TextTrack()
        unset.language = 0
        unset.samples = track.samples
        unset.chunks = [1]
        let camera = Writer.file(unset)
        #expect(try Film.metadata(camera).track(id: 2)?.language == nil, "an MP4's 0 is no language")
        let disabled = try Film.edited(camera, track: 2) { $0.isEnabled = false }
        #expect(
            try Film.packedLanguage(track: 2, in: Film.saved(disabled, camera).0) == 0,
            "left empty, it is the file's own"
        )
    }

    // MARK: - Refusals

    @Test(
        "A track left out, a language that is no tag, a long title and a fragmented file are refused"
    )
    func refusals() throws {
        let data = try Film.bytes("ungrouped.mp4")
        var fewer = try Film.metadata(data)
        fewer.tracks.removeLast()
        #expect(throws: MP4FilmEditRefusal.tracksDiffer) { try Film.plan(fewer, data) }

        let wrong = try Film.edited(data, track: 2) { $0.language = "not a tag" }
        #expect(throws: MP4FilmEditRefusal.notALanguage) { try Film.plan(wrong, data) }

        let long = try Film.retitled(data, String(repeating: "t", count: 70 * 1024))
        #expect(throws: MP4FilmEditRefusal.textTooLong) { try Film.plan(long, data) }

        let fragmented = data + Data(
            Writer.box("moof", Writer.box("mfhd", Writer.be32(0), Writer.be32(1)))
        )
        let edited = try Film.edited(fragmented, track: 2) { $0.isEnabled = false }
        #expect(throws: MP4FilmEditRefusal.unusualLayout) { try Film.plan(edited, fragmented) }

        #expect(try Film.plan(Film.metadata(data), data) == nil)
    }
}
