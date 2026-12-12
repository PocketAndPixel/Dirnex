import Foundation
import Testing

@testable import DirnexCore

/// The sound and the subtitles last picked, kept for the files opened after (PLAN.md §M45 ▸ Slice 9).
@Suite("Media track picks")
struct MediaTrackPicksTests {
    private struct Sound: MediaSoundCandidate, Equatable {
        let id: Int
        let soundLanguage: String?
        var isDefault = false
        var isSecondarySound = false
        var name: String?
    }

    @Test("a sound opens in the language picked, else in the app's, else on the file's default")
    func sound() {
        let sounds = [
            Sound(id: 1, soundLanguage: "ukr", isDefault: true),
            Sound(id: 2, soundLanguage: "eng", isSecondarySound: true),
            Sound(id: 3, soundLanguage: "eng"),
            Sound(id: 4, soundLanguage: "eng", isDefault: true),
            Sound(id: 5, soundLanguage: "rus")
        ]
        func opens(picked: String?, in language: String?) -> Int? {
            MediaSoundChoice.preferred(
                sounds,
                picked: picked.map { SoundPick(language: $0) },
                language: language
            )?.id
        }
        #expect(opens(picked: "en", in: "ru") == 4, "the default within the language picked")
        #expect(opens(picked: "ru", in: "en") == 5)
        #expect(opens(picked: "de", in: "ru") == 5)
        #expect(opens(picked: "de", in: "fr") == 1)
        #expect(opens(picked: nil, in: "ru") == 5)
        #expect(
            MediaSoundChoice.preferred(
                Array(sounds[...1]),
                picked: SoundPick(language: "en"),
                language: nil
            )?.id == 1,
            "a commentary is not what the language was picked for"
        )
    }

    @Test("among the sounds in the language picked, the studio picked plays, where the file has it")
    func studio() {
        let sounds = [
            Sound(id: 1, soundLanguage: "rus", isDefault: true, name: "Studio A"),
            Sound(id: 2, soundLanguage: "rus"),
            Sound(id: 3, soundLanguage: "rus", name: "Studio B"),
            Sound(id: 4, soundLanguage: "rus", name: ""),
            Sound(id: 5, soundLanguage: "eng", isDefault: true, name: "Original"),
            Sound(id: 6, soundLanguage: "eng", name: "Studio B")
        ]
        func opens(_ language: String, _ name: String?, of sounds: [Sound]) -> Int? {
            MediaSoundChoice.preferred(
                sounds,
                picked: SoundPick(language: language, name: name),
                language: "en"
            )?.id
        }
        #expect(opens("ru", "Studio B", of: sounds) == 3)
        #expect(opens("ru", "studio b", of: sounds) == 3)
        #expect(opens("ru", "Studio C", of: sounds) == 1, "the file's own choice in the language")
        #expect(opens("ru", nil, of: sounds) == 1)
        #expect(opens("ru", "", of: sounds) == 1, "a name that says nothing finds none")
        #expect(
            opens("ru", "Studio B", of: Array(sounds[4...])) == 5,
            "a name in its language alone"
        )
    }

    @Test("a plan plays the sound picked, when this Mac decodes it")
    func plan() {
        let tracks = [("rus", "A_AC3"), ("eng", "A_AC3"), ("ukr", "A_DTS")].enumerated()
            .map { place, sound in
                var track = MatroskaTrack()
                track.number = UInt64(place + 1)
                track.kind = .audio
                (track.language, track.codecID) = sound
                return track
            }
        func plays(picked: String?) -> UInt64? {
            let picked = picked.map { SoundPick(language: $0) }
            return MatroskaPlaybackPlan(tracks: tracks, picked: picked, language: "ru") {
                $0.codecID != "A_DTS"
            }.audio?.number
        }
        #expect(plays(picked: "en") == 2)
        #expect(plays(picked: "uk") == 1)
        #expect(plays(picked: nil) == 1)
    }

    @Test("picks read back as they were written, and nothing picked writes nothing")
    func stored() {
        let subtitles: [SubtitlePick?] = [nil, .off, .track(language: nil, kind: .full)]
            + SubtitleKind.allCases.map { .track(language: "ru", kind: $0, name: "Studio A") }
            + [.track(language: "en", kind: .full, isPicture: true)]
        let sounds = [nil, SoundPick(language: "en"), SoundPick(language: "ru", name: "Studio B")]
        for subtitle in subtitles {
            for sound in sounds {
                let picks = MediaTrackPicks(sound: sound, subtitle: subtitle)
                #expect(MediaTrackPicks(stored: picks.stored) == picks, "\(picks)")
            }
        }
        #expect(MediaTrackPicks().stored.isEmpty)
    }

    /// What is in the defaults of everybody who has picked a track, so these spellings cannot change.
    @Test("the spellings kept on disk")
    func spellings() {
        #expect(
            MediaTrackPicks(sound: SoundPick(language: "ru", name: "Dub"), subtitle: .off).stored
                == ["sound": "ru", "soundName": "Dub", "subtitle": "off"]
        )
        let kinds = SubtitleKind.allCases.map {
            MediaTrackPicks(subtitle: .track(language: "en", kind: $0, name: "Dub")).stored
        }
        #expect(kinds == ["full", "sdh", "forced"].map {
            ["subtitle": $0, "subtitleLanguage": "en", "subtitleName": "Dub"]
        })
        #expect(
            MediaTrackPicks(subtitle: .track(language: "en", kind: .forced, isPicture: true)).stored
                == ["subtitle": "forced", "subtitleLanguage": "en", "subtitleForm": "pictures"]
        )
    }

    @Test("a kind this build does not know reads as no subtitle picked, and the sound is kept")
    func unknown() {
        let stored = ["sound": "en", "subtitle": "karaoke", "subtitleLanguage": "ja"]
        #expect(MediaTrackPicks(stored: stored) == MediaTrackPicks(sound: SoundPick(language: "en")))
    }
}
