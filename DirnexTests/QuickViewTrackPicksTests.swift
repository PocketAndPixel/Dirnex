import AppKit
import AVFoundation
import DirnexCore
import Testing

@testable import Dirnex

/// The sound and the subtitles picked in one movie, kept for the next (PLAN.md §M45 ▸ Slice 9): the
/// header's menus, ⌥⌘P, ⌥⌘T and AVKit's own menu each count as a pick, and nothing else does.
///
/// Every surface here is handed a store of the test's own, for the reason `QuickViewTrackPicksStore`
/// gives; one left alone keeps its picks to itself.
@Suite("Quick View ▸ tracks picked are kept for the next movie")
@MainActor
struct QuickViewTrackPicksTests {
    private func surface(
        _ store: QuickViewTrackPicksStore,
        language: String? = "en"
    ) -> QuickViewPreviewView {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        view.trackPicks = store
        view.ensureMediaView().soundLanguage = language
        return view
    }

    private func show(_ url: URL, on view: QuickViewPreviewView) async throws -> QuickViewMediaView {
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        return try #require(view.mediaView)
    }

    /// Until AVFoundation is done choosing for itself, after which a change is somebody's pick.
    private func ready(_ media: QuickViewMediaView) async throws -> AVPlayerItem {
        let item = try #require(media.player.currentItem)
        try await settleUntil(within: Self.budget) {
            item.status == .readyToPlay && media.mp4Subtitles?.isSettled != false
        }
        return item
    }

    /// Only ever waits for something. A full run starves the main actor for a minute (seen 2026-12-12).
    private static let budget = Duration.seconds(120)

    /// The language and the name of what `media` plays and shows, or "Off" for no subtitles.
    private func tracks(_ media: QuickViewMediaView) -> [String?] {
        let sound = media.sounds.first { $0.id == media.playingSound }
        let subtitle = media.subtitles.first { $0.id == media.showingSubtitle }
        return [
            MediaLanguage.primary(sound?.language),
            media.showingSubtitle == nil
                ? "Off" : "\(MediaLanguage.primary(subtitle?.language) ?? "?") \(subtitle?.name ?? "")"
        ]
    }

    /// An episode: English and Russian sounds and a German commentary, then subtitles in both
    /// languages, full, forced and SDH, with a commentary's. `order` moves the languages about, so the
    /// same choice has other numbers in another episode.
    private func episode(
        in tree: TempDirectory,
        _ name: String,
        order: [String] = ["eng", "rus"]
    ) async throws -> URL {
        let url = tree.root.appendingPathComponent(name)
        var sounds = order.map { MatroskaFixtures.Sound(codecID: "A_AAC", language: $0) }
        sounds.append(MatroskaFixtures.Sound(codecID: "A_AAC", language: "ger", name: "Commentary"))
        let subtitles = order.flatMap { language in
            ["Commentary", "Forced", "SDH", "Full"].map {
                MatroskaFixtures.Subtitle(codecID: "S_TEXT/UTF8", language: language, name: $0)
            }
        }
        try await MatroskaFixtures.writeFilm(to: url, sounds: sounds, subtitles: subtitles)
        return url
    }

    private func pick(_ language: String, _ name: String, in media: QuickViewMediaView) throws {
        let track = try #require(media.subtitles.first {
            MediaLanguage.primary($0.language) == language && $0.name == name
        })
        media.selectSubtitle(track.id)
    }

    @Test(
        "a sound and a subtitle picked in one episode are those the next opens on, wherever it opens"
    )
    func nextEpisode() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let first = try await episode(in: tree, "first.mkv")
        let second = try await episode(in: tree, "second.mkv", order: ["rus", "eng"])
        let store = QuickViewTrackPicksStore(defaults: nil)
        let view = surface(store)
        var media = try await show(first, on: view)
        #expect(tracks(media) == ["en", "en Full"], "nothing picked: the app's language")
        let russian = try #require(media.sounds.first { $0.language == "rus" })
        media.selectSound(russian.id)
        try pick("ru", "Full", in: media)
        media = try await show(second, on: view)
        #expect(tracks(media) == ["ru", "ru Full"])
        // Another Quick View, as another pane or size has, and an MP4, which AVFoundation plays.
        let other = surface(store)
        media = try await show(first, on: other)
        #expect(tracks(media) == ["ru", "ru Full"])
        media = try await show(QuickViewMediaFixtures.mp4("ungrouped.mp4"), on: other)
        #expect(tracks(media) == ["ru", "ru full"])
        media.stop()
        // One picked there is kept as well.
        media = try await show(QuickViewMediaFixtures.mp4("lavf-grouped.mp4"), on: other)
        #expect(tracks(media).first == "ru")
        let english = try #require(media.sounds.first { MediaLanguage.matches($0.language, "en") })
        media.selectSound(english.id)
        media = try await show(first, on: view)
        #expect(tracks(media) == ["en", "ru Full"], "each is kept on its own")
        media.stop()
        // A surface nobody handed the store opens in the app's language.
        media = try await show(second, on: surface(QuickViewTrackPicksStore(defaults: nil)))
        #expect(tracks(media) == ["en", "en Full"])
        media.stop()
    }

    /// What most of the films here that carry several sounds in a language are: a dub by each studio.
    @Test(
        "with several dubs and subtitles in a language, the next episode stays on the studio picked"
    )
    func studios() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        func episode(_ name: String, _ studios: [String]) async throws -> URL {
            let url = tree.root.appendingPathComponent(name)
            try await MatroskaFixtures.writeFilm(
                to: url,
                sounds: studios.map {
                    MatroskaFixtures.Sound(codecID: "A_AAC", language: "rus", name: $0)
                },
                subtitles: studios.map {
                    MatroskaFixtures.Subtitle(codecID: "S_TEXT/UTF8", language: "rus", name: $0)
                }
            )
            return url
        }
        func playing(_ media: QuickViewMediaView) -> [String?] {
            [
                media.sounds.first { $0.id == media.playingSound }?.name,
                media.subtitles.first { $0.id == media.showingSubtitle }?.name
            ]
        }
        let first = try await episode("first.mkv", ["Studio A", "Studio B", "Studio C"])
        let second = try await episode("second.mkv", ["Studio C", "Studio A", "Studio B"])
        let without = try await episode("third.mkv", ["Studio D", "Studio A"])
        let view = surface(QuickViewTrackPicksStore(defaults: nil), language: "ru")
        var media = try await show(first, on: view)
        #expect(playing(media) == ["Studio A", "Studio A"])
        media.selectSound(try #require(media.sounds.first { $0.name == "Studio B" }).id)
        try pick("ru", "Studio C", in: media)
        media = try await show(second, on: view)
        #expect(playing(media) == ["Studio B", "Studio C"])
        media = try await show(without, on: view)
        #expect(
            playing(media) == ["Studio D", "Studio D"],
            "neither is here: the first in the language"
        )
        media = try await show(first, on: view)
        #expect(playing(media) == ["Studio B", "Studio C"], "and both are still what was picked")
        media.stop()
    }

    @Test("Off holds in the next movie, and so does the kind of subtitle picked")
    func offAndKinds() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let first = try await episode(in: tree, "first.mkv")
        let second = try await episode(in: tree, "second.mkv", order: ["rus", "eng"])
        let film = QuickViewMediaFixtures.mp4("ungrouped.mp4")
        let view = surface(QuickViewTrackPicksStore(defaults: nil))
        var media = try await show(first, on: view)
        let header = try #require(view.headerView)
        header.subtitleMenu.performActionForItem(at: 0)
        for url in [second, film] {
            media = try await show(url, on: view)
            #expect(tracks(media).last == "Off", "\(url.lastPathComponent)")
        }
        // ⌥⌘T from Off: the film's first track, forced Russian.
        view.selectNextMediaSubtitle()
        media = try await show(second, on: view)
        #expect(tracks(media).last == "ru Forced")
        try pick("en", "SDH", in: media)
        for (url, expected) in [(first, "en SDH"), (film, "en SDH")] {
            media = try await show(url, on: view)
            #expect(tracks(media).last == expected, "\(url.lastPathComponent)")
        }
        media.stop()
    }

    @Test("a commentary is picked for this movie alone, and ⌥⌘P's steps past it are kept")
    func commentary() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try await episode(in: tree, "first.mkv")
        let store = QuickViewTrackPicksStore(defaults: nil)
        let view = surface(store)
        let media = try await show(url, on: view)
        media.selectSound(99)
        media.selectSubtitle(99)
        #expect(store.picks == MediaTrackPicks(), "tracks the file does not have")
        let commentary = try #require(media.sounds.last)
        media.selectSound(commentary.id)
        #expect(media.playingSound == commentary.id)
        #expect(store.picks == MediaTrackPicks(), "German was not what was picked")
        view.selectNextMediaSound()
        #expect(store.picks == MediaTrackPicks(sound: SoundPick(language: "en")))
        media.stop()
    }

    /// A choice AVFoundation makes while a file opens would otherwise be kept as somebody's pick, and the
    /// next movie would open on it. Asked in languages that part from this Mac's and the file's default.
    @Test("opening and playing a movie picks nothing, whoever plays it")
    func openingPicksNothing() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let grouped = tree.root.appendingPathComponent("sounds.mp4")
        try await QuickViewMediaFixtures.writeSounds(
            to: grouped,
            languages: ["rus", "eng"],
            grouped: true
        )
        let names = ["ungrouped.mp4", "lavf-grouped.mp4", "lavf-text.mov"]
        let files = try await [grouped, episode(in: tree, "first.mkv")]
            + names.map(QuickViewMediaFixtures.mp4)
        for language in ["ru", "en", "de"] {
            let store = QuickViewTrackPicksStore(defaults: nil)
            let view = surface(store, language: language)
            for url in files {
                let media = try await show(url, on: view)
                if media.player.currentItem != nil { _ = try await ready(media) }
                media.togglePlayback()
                try await settleUntil(within: Self.budget) {
                    (media.sampleBufferPlayer?.currentSeconds ?? media.player.currentTime().seconds) > 0.3
                }
                media.stop()
                #expect(store.picks == MediaTrackPicks(), "\(url.lastPathComponent) in \(language)")
            }
        }
    }

    @Test("a pick made in AVKit's own menu is kept too, its Off included")
    func pickedInAVKit() async throws {
        let store = QuickViewTrackPicksStore(defaults: nil)
        let view = surface(store)
        let media = try await show(QuickViewMediaFixtures.mp4("lavf-grouped.mp4"), on: view)
        let item = try await ready(media)
        let sounds = try #require(try await item.asset.loadMediaSelectionGroup(for: .audible))
        let lines = try #require(try await item.asset.loadMediaSelectionGroup(for: .legible))
        func option(_ group: AVMediaSelectionGroup) throws -> AVMediaSelectionOption {
            try #require(group.options.first {
                MediaLanguage.matches($0.extendedLanguageTag, "ru")
                    && !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
            })
        }
        item.select(try option(sounds), in: sounds)
        try await settleUntil(within: Self.budget) { store.picks.sound?.language == "ru" }
        #expect(store.picks.subtitle == nil)
        item.select(try option(lines), in: lines)
        try await settleUntil(within: Self.budget) {
            store.picks.subtitle == .track(language: "ru", kind: .full)
        }
        // Lines Dirnex does not draw, such as a translation AVFoundation offers: no track of the file's.
        let forcedLines = try #require(lines.options.first {
            $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
        })
        item.select(forcedLines, in: lines)
        try await settleUntil(within: Self.budget) { media.showingSubtitle == nil }
        #expect(store.picks.subtitle == .track(language: "ru", kind: .full))
        media.selectSubtitle(media.subtitles.first?.id)
        item.select(nil, in: lines)
        try await settleUntil(within: Self.budget) { store.picks.subtitle == .off }
        media.stop()
    }
}
