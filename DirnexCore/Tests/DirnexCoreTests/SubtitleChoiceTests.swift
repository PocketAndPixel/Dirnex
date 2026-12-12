import Foundation
import Testing

@testable import DirnexCore

/// Which subtitle shows when a film opens, and which the key steps to (PLAN.md §M45 ▸ Slices 4 and 9).
@Suite("Subtitle choice")
struct SubtitleChoiceTests {
    struct Track: SubtitleCandidate, Equatable {
        var subtitleLanguage: String?
        var isForcedSubtitle = false
        var isHearingImpairedSubtitle = false
        var isCommentarySubtitle = false
        var isNamedFullSubtitle = false
        var isPictureSubtitle = false
        var isDefault = false
        var name: String? = ""
    }

    /// Two languages with all three kinds each, the least wanted first.
    private static let film = ["rus", "eng"].flatMap { (language: String) in
        [
            Track(subtitleLanguage: language, isForcedSubtitle: true, name: "\(language) forced"),
            Track(
                subtitleLanguage: language,
                isHearingImpairedSubtitle: true,
                name: "\(language) sdh"
            ),
            Track(subtitleLanguage: language, name: "\(language) full")
        ]
    }

    /// `film` without the tracks named.
    private func film(without names: String...) -> [Track] {
        Self.film.filter { !names.contains($0.name ?? "") }
    }

    @Test("with nothing picked the app's language shows, whatever the sound: full, then SDH")
    func appLanguageSubtitles() {
        for sound in ["rus", "en-US", "deu", "und", nil] {
            func opens(_ tracks: [Track]) -> String? {
                SubtitleChoice.atOpen(tracks, sound: sound, language: "ru")?.name
            }
            #expect(opens(Self.film) == "rus full", "\(sound ?? "no sound")")
            #expect(opens(film(without: "rus full")) == "rus sdh", "\(sound ?? "no sound")")
        }
    }

    @Test("with none of the film's lines in the language, the forced track that goes with the sound")
    func forcedInSoundLanguage() {
        let tracks = film(without: "rus full", "rus sdh")
        func opens(_ tracks: [Track], sound: String?, in language: String? = "ru") -> String? {
            SubtitleChoice.atOpen(tracks, sound: sound, language: language)?.name
        }
        #expect(opens(tracks, sound: "ru-RU") == "rus forced")
        #expect(opens(tracks, sound: "eng") == "eng forced", "the one for the sound, not the app's")
        #expect(opens(tracks, sound: "deu") == nil, "no forced track goes with it")
        for sound in [nil, "und"] as [String?] {
            #expect(opens(tracks, sound: sound) == "rus forced", "the app's, with the sound unknown")
            #expect(opens(tracks, sound: sound, in: "de") == nil)
            #expect(opens(tracks, sound: sound, in: nil) == nil)
        }
        #expect(opens(Self.film, sound: "eng", in: "de") == "eng forced")
        #expect(opens(film(without: "eng forced"), sound: "eng", in: "de") == nil)
    }

    @Test("among equals the one named full goes first, then the file's default, then its order")
    func defaults() {
        let first = Track(subtitleLanguage: "fre", name: "first")
        let marked = Track(subtitleLanguage: "fr-CA", isDefault: true, name: "default")
        let named = Track(subtitleLanguage: "fra", isNamedFullSubtitle: true, name: "named")
        func opens(_ tracks: Track...) -> String? {
            SubtitleChoice.atOpen(tracks, sound: "eng", language: "fr")?.name
        }
        #expect(opens(first, marked, named) == "named")
        #expect(opens(first, marked) == "default")
        #expect(opens(first) == "first")
    }

    @Test("among tracks alike the one of the name picked goes first, in the language picked alone")
    func studioPicked() {
        let tracks = ["rus", "eng"].flatMap { (language: String) in
            [
                Track(
                    subtitleLanguage: language,
                    isNamedFullSubtitle: true,
                    name: "\(language) Full"
                ),
                Track(subtitleLanguage: language, name: "Studio A"),
                Track(subtitleLanguage: language, isForcedSubtitle: true, name: "\(language) Forced"),
                Track(subtitleLanguage: language, isForcedSubtitle: true, name: "Studio A")
            ]
        }
        func opens(_ tracks: [Track], _ kind: SubtitleKind, _ name: String?) -> Track? {
            let pick = SubtitlePick.track(language: "ru", kind: kind, name: name)
            return SubtitleChoice.atOpen(tracks, picked: pick, sound: nil, language: "en")
        }
        #expect(opens(tracks, .full, "studio a") == tracks[1])
        #expect(opens(tracks, .full, "Studio B") == tracks[0])
        #expect(opens(tracks, .forced, "Studio A") == tracks[3])
        #expect(opens(tracks, .forced, nil) == tracks[2])
        #expect(opens(Array(tracks[4...]), .full, "Studio A") == tracks[4])
    }

    @Test("a commentary's lines never show on their own")
    func commentary() {
        var commentary = Track(subtitleLanguage: "eng", isDefault: true, name: "commentary")
        commentary.isCommentarySubtitle = true
        func opens(_ tracks: [Track], picked: SubtitlePick? = nil) -> String? {
            SubtitleChoice.atOpen(tracks, picked: picked, sound: "eng", language: "en")?.name
        }
        #expect(opens([commentary]) == nil)
        #expect(opens([commentary] + film(without: "eng full")) == "eng sdh")
        #expect(opens([commentary], picked: .track(language: "en", kind: .full)) == nil)
    }

    @Test("Off once picked shows nothing, in any file")
    func offPicked() {
        for sound in ["rus", "eng", nil] {
            #expect(
                SubtitleChoice.atOpen(Self.film, picked: .off, sound: sound, language: "ru") == nil
            )
        }
    }

    @Test("what was picked shows again: its language before the app's, its kind before the others")
    func picked() {
        func opens(_ tracks: [Track], _ language: String?, _ kind: SubtitleKind) -> String? {
            SubtitleChoice.atOpen(
                tracks, picked: .track(language: language, kind: kind), sound: "rus", language: "ru"
            )?.name
        }
        #expect(opens(Self.film, "en", .full) == "eng full")
        #expect(opens(Self.film, "en", .hearingImpaired) == "eng sdh")
        #expect(opens(Self.film, "en", .forced) == "eng forced")
        // A kind the file does not have in the language gives way before the language does.
        #expect(opens(film(without: "eng full"), "en", .full) == "eng sdh")
        #expect(opens(film(without: "eng sdh"), "en", .hearingImpaired) == "eng full")
        // A language it does not have gives way to the app's.
        #expect(opens(Self.film, "fr", .full) == "rus full")
        #expect(opens(Self.film, "fr", .hearingImpaired) == "rus sdh")
        #expect(opens(film(without: "eng full", "eng sdh"), "en", .full) == "rus full")
    }

    @Test(
        "forced once picked stays forced: the sound's where its language has none, never a full one"
    )
    func forcedPicked() {
        func opens(_ tracks: [Track], sound: String?) -> String? {
            SubtitleChoice.atOpen(
                tracks, picked: .track(language: "en", kind: .forced), sound: sound, language: "ru"
            )?.name
        }
        #expect(opens(Self.film, sound: "rus") == "eng forced")
        #expect(opens(film(without: "eng forced"), sound: "rus") == "rus forced")
        #expect(opens(film(without: "eng forced"), sound: "eng") == nil)
        #expect(opens(film(without: "eng forced", "rus forced"), sound: "rus") == nil)
    }

    @Test("a track whose file named no language is picked again in the next, and is never the app's")
    func noLanguage() {
        let tracks = [
            Track(subtitleLanguage: "und", name: "unnamed"),
            Track(subtitleLanguage: "rus", name: "rus")
        ]
        func opens(_ tracks: [Track], picked: SubtitlePick?, in language: String?) -> String? {
            SubtitleChoice.atOpen(tracks, picked: picked, sound: nil, language: language)?.name
        }
        let pick = SubtitlePick.track(language: nil, kind: .full)
        #expect(opens(tracks, picked: pick, in: "ru") == "unnamed")
        #expect(opens([tracks[1]], picked: pick, in: "ru") == "rus")
        #expect(opens(tracks, picked: nil, in: "ru") == "rus")
        #expect(opens([tracks[0]], picked: nil, in: "ru") == nil)
        #expect(opens([tracks[0]], picked: nil, in: nil) == nil)
        let forced = Track(subtitleLanguage: "und", isForcedSubtitle: true, name: "forced")
        #expect(opens([forced], picked: nil, in: nil) == nil, "no language here either to match")
    }

    @Test("a track both forced and for the hard of hearing is forced: it has not every line")
    func kinds() {
        var track = Track()
        #expect(track.subtitleKind == .full)
        track.isHearingImpairedSubtitle = true
        #expect(track.subtitleKind == .hearingImpaired)
        track.isForcedSubtitle = true
        #expect(track.subtitleKind == .forced)
    }

    @Test("the key steps through the tracks, to none after the last, and from none to the first")
    func stepping() {
        #expect(SubtitleChoice.next(after: nil, in: [3, 4, 5]) == 3)
        #expect(SubtitleChoice.next(after: 3, in: [3, 4, 5]) == 4)
        #expect(SubtitleChoice.next(after: 5, in: [3, 4, 5]) == nil)
        #expect(SubtitleChoice.next(after: 9, in: [3, 4, 5]) == 3, "one no longer listed")
        #expect(SubtitleChoice.next(after: nil, in: [Int]()) == nil)
    }

    @Test("names that say forced, SDH and full, as release groups write them")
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
        for name in ["Full", "FULL", "Rus (Full)", "R5_full", "русские, полные", "(Полный перевод)"] {
            #expect(SubtitleChoice.namesFull(name), "\(name)")
        }
        for name in ["Forced", "Надписи", "Russian", ""] {
            #expect(!SubtitleChoice.namesFull(name), "\(name)")
        }
        #expect(!SubtitleChoice.namesFull(nil))
    }
}
