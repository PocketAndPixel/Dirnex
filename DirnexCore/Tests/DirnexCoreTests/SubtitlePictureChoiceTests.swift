import Testing

@testable import DirnexCore

/// A track of pictures among the subtitles a film opens on (PLAN.md §M45 ▸ Slice 8).
@Suite("Subtitle choice ▸ pictures")
struct SubtitlePictureChoiceTests {
    private typealias Track = SubtitleChoiceTests.Track

    @Test("text goes before pictures alike in kind and language, and pictures first once picked")
    func pictures() {
        func track(
            _ name: String,
            _ language: String = "rus",
            isForced: Bool = false,
            isPicture: Bool = true
        ) -> Track {
            Track(
                subtitleLanguage: language,
                isForcedSubtitle: isForced,
                isPictureSubtitle: isPicture,
                name: name
            )
        }
        let tracks = [
            track("forced pictures", isForced: true), track("full pictures"),
            track("forced text", isForced: true, isPicture: false),
            track("full text", isPicture: false),
            track("eng pictures", "eng")
        ]
        func opens(_ tracks: [Track], picked: SubtitlePick? = nil) -> String? {
            SubtitleChoice.atOpen(tracks, picked: picked, sound: "rus", language: "ru")?.name
        }
        #expect(opens(tracks) == "full text")
        #expect(opens(Array(tracks[..<3])) == "full pictures", "the kind goes before the form")
        #expect(opens([tracks[0], tracks[2]]) == "forced text")
        #expect(opens([tracks[0], tracks[4]]) == "forced pictures")
        func picked(_ language: String, _ kind: SubtitleKind, isPicture: Bool) -> SubtitlePick {
            .track(language: language, kind: kind, name: nil, isPicture: isPicture)
        }
        #expect(opens(tracks, picked: picked("ru", .full, isPicture: true)) == "full pictures")
        #expect(opens(tracks, picked: picked("ru", .full, isPicture: false)) == "full text")
        #expect(opens(tracks, picked: picked("ru", .forced, isPicture: true)) == "forced pictures")
        #expect(
            opens(Array(tracks[2...]), picked: picked("ru", .full, isPicture: true)) == "full text",
            "a file with no pictures in the language still shows its text"
        )
        #expect(opens(tracks, picked: picked("en", .full, isPicture: false)) == "eng pictures")
    }

    @Test("a picked track's name is looked for among tracks of its form, then among the rest")
    func namedPictures() {
        var tracks = [
            Track(subtitleLanguage: "rus", name: "Studio A"),
            Track(subtitleLanguage: "rus", name: "Text")
        ]
        tracks += tracks.map { track in
            var track = track
            track.isPictureSubtitle = true
            return track
        }
        func opens(_ tracks: [Track], _ name: String, isPicture: Bool) -> Track? {
            let pick = SubtitlePick.track(
                language: "ru",
                kind: .full,
                name: name,
                isPicture: isPicture
            )
            return SubtitleChoice.atOpen(tracks, picked: pick, sound: nil, language: "ru")
        }
        #expect(opens(tracks, "Text", isPicture: true) == tracks[3])
        #expect(opens(tracks, "Text", isPicture: false) == tracks[1])
        #expect(opens(Array(tracks[..<2]), "Text", isPicture: true) == tracks[1])
    }
}
