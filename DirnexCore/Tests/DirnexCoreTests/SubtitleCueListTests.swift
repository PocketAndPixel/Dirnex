import Foundation
import Testing

@testable import DirnexCore

/// Cues kept as they are read, once each, and found by time (PLAN.md §M45 ▸ Slice 4); and which track
/// shows as a file opens, and which the key steps to.
@Suite("Subtitle cues and choice")
struct SubtitleCueListTests {
    private static let second: Int64 = 1_000_000_000

    private func cue(_ start: Double, _ end: Double?, _ text: String) -> SubtitleCue {
        SubtitleCue(
            start: Int64(start * Double(Self.second)),
            end: end.map { Int64($0 * Double(Self.second)) },
            lines: [[SubtitleRun(text)]]
        )
    }

    private func texts(_ list: SubtitleCueList, at seconds: Double) -> [String] {
        list.showing(at: Int64(seconds * Double(Self.second))).map { $0.lines[0][0].text }
    }

    @Test("a cue shows from its start until its end, not at its end")
    func span() {
        var list = SubtitleCueList()
        list.insert(cue(1, 3, "a"))
        #expect(texts(list, at: 0.999).isEmpty)
        #expect(texts(list, at: 1) == ["a"])
        #expect(texts(list, at: 2.999) == ["a"])
        #expect(texts(list, at: 3).isEmpty)
    }

    @Test("cues that overlap show together, in the order they start, whatever order they came in")
    func overlap() {
        var list = SubtitleCueList()
        list.insert(cue(2, 5, "sign"))
        list.insert(cue(1.5, 3, "dialogue"))
        list.insert(cue(0, 60, "long"))
        list.insert(cue(4, 4.5, "late"))
        #expect(texts(list, at: 2.5) == ["long", "dialogue", "sign"])
        #expect(texts(list, at: 4.2) == ["long", "sign", "late"])
        #expect(list.cues.map(\.start) == list.cues.map(\.start).sorted())
    }

    @Test("a cue read again after a seek back is kept once; another at the same start is kept too")
    func duplicates() {
        var list = SubtitleCueList()
        let added = [cue(1, 2, "a"), cue(1, 2, "a"), cue(1, 2, "b"), cue(1, 3, "a")].map { list.insert(
            $0
        ) }
        #expect(added == [true, false, true, true])
        #expect(list.cues.count == 3)
        #expect(texts(list, at: 1.5) == ["a", "b", "a"])
    }

    @Test("a cue with no end goes when the next starts, and after five seconds with none after it")
    func openEnded() {
        var list = SubtitleCueList()
        list.insert(cue(1, nil, "open"))
        #expect(texts(list, at: 5.9) == ["open"])
        #expect(texts(list, at: 6).isEmpty)
        list.insert(cue(3, 4, "next"))
        #expect(texts(list, at: 2.9) == ["open"])
        #expect(texts(list, at: 3) == ["next"])
    }

    @Test(
        "a cue of a packet: its time, its time plus its duration, its parsed lines; none for no text"
    )
    func fromPacket() throws {
        func packet(_ text: String, duration: Int64?) -> MediaPacket {
            MediaPacket(
                track: 3, time: 1_500_000_000, duration: duration, data: Data(text.utf8),
                isKeyframe: true, frameCount: nil, isPreroll: false
            )
        }
        let cue = try #require(
            SubtitleCue(packet("<i>a</i>\nb", duration: 2_000_000_000), format: .subRip)
        )
        #expect(cue.start == 1_500_000_000)
        #expect(cue.end == 3_500_000_000)
        #expect(cue.lines == [[SubtitleRun("a", .italic)], [SubtitleRun("b")]])
        #expect(SubtitleCue(packet("x", duration: nil), format: .subRip)?.end == nil)
        #expect(SubtitleCue(packet("  \r\n", duration: 1), format: .subRip) == nil)
        #expect(SubtitleCue(packet("0,0,Default,,0,0,0,,{\\an8}", duration: 1), format: .ass) == nil)
    }

    // MARK: - Choice

    private struct Track: SubtitleCandidate, Equatable {
        var subtitleLanguage: String?
        var isForcedSubtitle = false
        var isHearingImpairedSubtitle = false
        var isDefault = false
        var name = ""
    }

    @Test("sound in the app's language: the forced track in it shows, nothing else does")
    func forcedInSoundLanguage() {
        let tracks = [
            Track(subtitleLanguage: "rus", isDefault: true, name: "full"),
            Track(subtitleLanguage: "eng", isForcedSubtitle: true, name: "eng forced"),
            Track(subtitleLanguage: "ru-RU", isForcedSubtitle: true, name: "rus forced")
        ]
        #expect(SubtitleChoice.atOpen(tracks, sound: "rus", language: "ru")?.name == "rus forced")
        #expect(SubtitleChoice.atOpen(tracks, sound: "en-US", language: "en")?.name == "eng forced")
        #expect(SubtitleChoice.atOpen(Array(tracks.prefix(1)), sound: "rus", language: "ru") == nil)
    }

    @Test("sound not in the app's language: its plain subtitles show, then SDH, never forced")
    func appLanguageSubtitles() {
        let tracks = [
            Track(subtitleLanguage: "rus", isForcedSubtitle: true, name: "rus forced"),
            Track(subtitleLanguage: "rus", isHearingImpairedSubtitle: true, name: "rus sdh"),
            Track(subtitleLanguage: "rus", name: "rus full"),
            Track(subtitleLanguage: "eng", isForcedSubtitle: true, name: "eng forced")
        ]
        #expect(SubtitleChoice.atOpen(tracks, sound: "eng", language: "ru")?.name == "rus full")
        #expect(
            SubtitleChoice.atOpen(Array(tracks.prefix(2)), sound: "eng", language: "ru")?.name == "rus sdh"
        )
        // No full track in the app's language: the forced one that goes with the sound.
        #expect(
            SubtitleChoice.atOpen([tracks[0], tracks[3]], sound: "eng", language: "ru")?.name == "eng forced"
        )
    }

    @Test("the file's default goes first among equals, then the file's order")
    func defaults() {
        let tracks = [
            Track(subtitleLanguage: "fre", name: "first"),
            Track(subtitleLanguage: "fr-CA", isDefault: true, name: "default")
        ]
        #expect(SubtitleChoice.atOpen(tracks, sound: "eng", language: "fr")?.name == "default")
        #expect(SubtitleChoice.atOpen([tracks[0]], sound: "eng", language: "fr")?.name == "first")
    }

    @Test("a sound of unknown language takes the forced track in the app's language, and no other")
    func unknownSound() {
        let tracks = [
            Track(subtitleLanguage: "eng", name: "eng full"),
            Track(subtitleLanguage: "eng", isForcedSubtitle: true, name: "eng forced")
        ]
        for sound in [nil, "und"] as [String?] {
            #expect(
                SubtitleChoice.atOpen(tracks, sound: sound, language: "en")?.name == "eng forced"
            )
            #expect(SubtitleChoice.atOpen(tracks, sound: sound, language: "de") == nil)
            #expect(SubtitleChoice.atOpen(tracks, sound: sound, language: nil) == nil)
        }
        #expect(SubtitleChoice.atOpen(tracks, sound: "deu", language: nil) == nil, "no app language")
    }

    @Test("the key steps through the tracks, to none after the last, and from none to the first")
    func stepping() {
        #expect(SubtitleChoice.next(after: nil, in: [3, 4, 5]) == 3)
        #expect(SubtitleChoice.next(after: 3, in: [3, 4, 5]) == 4)
        #expect(SubtitleChoice.next(after: 5, in: [3, 4, 5]) == nil)
        #expect(SubtitleChoice.next(after: 9, in: [3, 4, 5]) == 3, "one no longer listed")
        #expect(SubtitleChoice.next(after: nil, in: [Int]()) == nil)
    }

    @Test("names that say forced and SDH, as release groups write them")
    func names() {
        for name in ["Forced", "forced", "Русский (Forced)", "English [Forced]", "FORCED (HDRezka)"] {
            #expect(SubtitleChoice.namesForced(name), "\(name)")
        }
        for name in ["Full", "SDH", "", "Signs"] {
            #expect(!SubtitleChoice.namesForced(name), "\(name)")
        }
        #expect(!SubtitleChoice.namesForced(nil))
        for name in ["SDH", "English [SDH]", "english (sdh)"] {
            #expect(SubtitleChoice.namesHearingImpaired(name), "\(name)")
        }
        #expect(!SubtitleChoice.namesHearingImpaired("Full"))
    }
}
