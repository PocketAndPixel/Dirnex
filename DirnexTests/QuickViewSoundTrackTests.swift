import AppKit
import AVFoundation
import DirnexCore
import Testing

@testable import Dirnex

/// A movie's sound tracks in Quick View (PLAN.md §M42 ▸ Sound tracks): a file opens on its sound in the
/// app's language, the header lists every sound and plays the one picked, and ⌥⌘P steps to the next.
///
/// Each test sets the media view's language rather than reading the app's, since the test host takes
/// whatever language the developer pinned Dirnex to (docs/NOTES.md ▸ Localization ▸ Switching
/// languages); `appLanguage` pins where the default comes from.
@Suite("Quick View sound tracks")
@MainActor
struct QuickViewSoundTrackTests {
    private func surface(language: String?) -> QuickViewPreviewView {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        view.ensureMediaView().soundLanguage = language
        return view
    }

    /// Show `url` and wait for the backend to say it is on screen. A minute, for the reason
    /// `QuickViewMediaTests.show` gives.
    private func show(_ url: URL, on view: QuickViewPreviewView) async throws -> QuickViewMediaView {
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
        return try #require(view.mediaView)
    }

    /// Only ever waits for something. A full run starves the main actor for a minute (seen 2026-12-12).
    private static let budget = Duration.seconds(120)

    /// A Matroska film with an English AAC sound, the default, then a Russian Opus one, and with
    /// `dts` a Ukrainian DTS one after them with no frames, which cannot play.
    private func film(in tree: TempDirectory, seconds: Int = 1, dts: Bool = false) async throws -> URL {
        let url = tree.root.appendingPathComponent("film.mkv")
        var sounds = [
            MatroskaFixtures.Sound(codecID: "A_AAC", language: "eng", isDefault: true),
            MatroskaFixtures.Sound(codecID: "A_OPUS", language: "rus")
        ]
        if dts { sounds.append(MatroskaFixtures.Sound(codecID: "A_DTS", language: "ukr")) }
        try await MatroskaFixtures.writeFilm(to: url, seconds: seconds, sounds: sounds)
        return url
    }

    /// An MP4 of a Russian sound, the default, then an English one, as alternatives.
    private func sounds(in tree: TempDirectory) async throws -> URL {
        let url = tree.root.appendingPathComponent("grouped.mp4")
        try await QuickViewMediaFixtures.writeSounds(
            to: url,
            languages: ["rus", "eng"],
            grouped: true
        )
        return url
    }

    /// The group AVFoundation gives the file `media` has up.
    private func group(of media: QuickViewMediaView) -> AVMediaSelectionGroup? {
        guard case let .group(group) = media.audibleOptions?.choosing else { return nil }
        return group
    }

    /// The IDs of the sounds AVPlayer plays of the file `media` has up.
    private func enabled(_ media: QuickViewMediaView) -> [CMPersistentTrackID] {
        (media.player.currentItem?.tracks ?? [])
            .filter { $0.isEnabled && $0.assetTrack?.mediaType == .audio }
            .compactMap { $0.assetTrack?.trackID }
    }

    @Test("the language is the app's, as its bundle resolved it")
    func appLanguage() {
        #expect(QuickViewMediaView().soundLanguage == Bundle.main.preferredLocalizations.first)
    }

    // MARK: - The core's player

    @Test("a Matroska film opens on its sound in the app's language, and on its default without one")
    func matroskaLanguage() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try await film(in: tree)
        for (language, expected) in [("ru", UInt64(3)), ("en", 2), ("de", 2), (nil, 2)] {
            let media = try await show(url, on: surface(language: language))
            #expect(media.sampleBufferPlayer != nil)
            #expect(media.playingSound == expected, "in \(language ?? "no language")")
            #expect(media.canSwitchSound)
            media.stop()
        }
    }

    @Test("a pick plays the other sound from where the player is, and it goes on playing")
    func matroskaSwitch() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "en")
        let media = try await show(try film(in: tree, seconds: 60), on: view)
        let player = try #require(media.sampleBufferPlayer)
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { player.currentSeconds > 0.3 }
        let before = player.currentSeconds
        media.selectSound(3)
        #expect(media.playingSound == 3)
        #expect(media.isPlaying)
        try await settleUntil(within: Self.budget) { player.currentSeconds > before + 0.5 }
        #expect(player.audioError == nil, "the sound renderer took Opus after AAC")
        #expect(view.headerView?.caption?.media?.playingSound == 3)
        media.selectSound(2)
        try await settleUntil(within: Self.budget) { player.currentSeconds > before + 1 }
        #expect(media.playingSound == 2 && player.audioError == nil)
        media.togglePlayback()
    }

    @Test("⌥⌘P steps through the sounds that play, past the one that cannot, and back to the first")
    func nextSound() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "en")
        let media = try await show(try film(in: tree, dts: true), on: view)
        #expect(media.sounds.map(\.id) == [2, 3, 4])
        #expect(media.sounds.map(\.isDecodable) == [true, true, false])
        view.selectNextMediaSound()
        #expect(media.playingSound == 3)
        view.selectNextMediaSound()
        #expect(media.playingSound == 2)
        #expect(
            CommandBinding.selector(for: "view.quickViewNextAudioTrack")
                == #selector(BrowserWindowController.nextQuickViewAudioTrack(_:))
        )
    }

    // MARK: - AVFoundation's player

    @Test("an MP4 whose sounds are alternatives opens on the app's language, and a pick switches it")
    func alternatives() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try await sounds(in: tree)
        for (language, expected) in [("en", UInt64(1)), ("ru", 0), ("de", 0)] {
            let media = try await show(url, on: surface(language: language))
            let item = try #require(media.player.currentItem)
            try await settleUntil(within: Self.budget) { item.status == .readyToPlay }
            #expect(media.playingSound == expected, "in \(language)")
            #expect(media.sounds.count == 2 && media.canSwitchSound)
            media.stop()
        }
        let view = surface(language: "en")
        let media = try await show(url, on: view)
        let item = try #require(media.player.currentItem)
        try await settleUntil(within: Self.budget) { item.status == .readyToPlay }
        media.selectSound(0)
        #expect(media.playingSound == 0)
        let group = try #require(group(of: media))
        #expect(
            item.currentMediaSelection.selectedMediaOption(in: group)?.extendedLanguageTag == "ru"
        )
        try await settleUntil(within: Self.budget) { view.headerView?.caption?.media?.playingSound == 0 }
        view.selectNextMediaSound()
        #expect(media.playingSound == 1)
    }

    /// Tracks in no alternate group are all enabled, and AVPlayer plays them together, as QuickTime
    /// Player does: a recording with a microphone on a track of its own is one of these, and its sounds
    /// name one language or none.
    @Test(
        "an MP4 whose sounds are not alternatives plays them together, with nothing to pick",
        arguments: [["eng", "eng"], ["und", "eng"]]
    )
    func together(languages: [String]) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("together.mp4")
        try await QuickViewMediaFixtures.writeSounds(to: url, languages: languages, grouped: false)
        let view = surface(language: "en")
        let media = try await show(url, on: view)
        #expect(media.sounds.isEmpty && !media.canSwitchSound && media.playingSound == nil)
        #expect(view.headerView?.caption?.media?.sounds.isEmpty == true)
        #expect(view.headerView?.soundButton.isHidden == true)
        let item = try #require(media.player.currentItem)
        try await settleUntil(within: Self.budget) { item.status == .readyToPlay }
        #expect(enabled(media).count == 2)
        media.stop()
    }

    /// Four films on Oleg's share are written this way, and each played its dubs over one another. The
    /// fixture is laid out as they are: a Russian "Dub" and "VO", then an English "Original".
    @Test("an MP4 whose sounds are in no group but name two languages plays one, the app's first")
    func ungroupedLanguages() async throws {
        let url = QuickViewMediaFixtures.mp4("ungrouped.mp4")
        for (language, expected) in [("en", UInt64(4)), ("ru", 2), ("de", 2)] {
            let media = try await show(url, on: surface(language: language))
            let item = try #require(media.player.currentItem)
            #expect(media.playingSound == expected, "in \(language)")
            try await settleUntil(within: Self.budget) { item.status == .readyToPlay }
            media.togglePlayback()
            try await settleUntil(within: Self.budget) { media.player.currentTime().seconds > 0.2 }
            #expect(enabled(media) == [CMPersistentTrackID(expected)], "in \(language)")
            media.stop()
        }
        let view = surface(language: "en")
        let media = try await show(url, on: view)
        #expect(media.sounds.map(\.name) == ["Dub", "VO", "Original"])
        #expect(media.sounds.map(\.codec) == ["AAC", "AAC", "AAC"])
        #expect(media.sounds.map(\.channels) == [1, 1, 1])
        #expect(view.headerView?.soundMenu.items.map(\.state) == [.off, .off, .on])
        view.headerView?.soundMenu.performActionForItem(at: 1)
        #expect(media.playingSound == 3 && enabled(media) == [3])
        #expect(view.headerView?.caption?.media?.playingSound == 3)
        view.selectNextMediaSound()
        view.selectNextMediaSound()
        #expect(media.playingSound == 2 && enabled(media) == [2], "past the last to the first")
        media.selectSound(9)
        #expect(enabled(media) == [2], "a sound the file does not have changes nothing")
        media.stop()
    }

    /// Three of the four films mark 7.1 E-AC-3 as AC-3 with nothing in that codec's box, which
    /// AVFoundation takes for stereo, where the same description counts eight.
    @Test("a sound's channels are the file's own count where it is more than two")
    func channelsCounted() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let films: [(String, [Int?])] = [("ungrouped.mp4", [8, 1, 1]), ("lavf-grouped.mp4", [8, 1])]
        for (name, expected) in films {
            let url = tree.root.appendingPathComponent(name)
            var film = try Data(contentsOf: QuickViewMediaFixtures.mp4(name))
            let sound = try #require(film.range(of: Data("mp4a".utf8)))
            film[sound.lowerBound + 21] = 8
            try film.write(to: url)
            let asset = AVURLAsset(url: url)
            let options = await QuickViewAudibleOptions.load(asset, names: MP4File.load(asset))
            #expect(options?.sounds.map(\.channels) == expected, "\(name)")
        }
    }
}

// MARK: - The header

extension QuickViewSoundTrackTests {
    @Test(
        "the header lists every sound, checks the playing one, greys the one that cannot play, and plays a pick"
    )
    func headerMenu() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "en")
        let media = try await show(try film(in: tree, dts: true), on: view)
        let header = try #require(view.headerView)
        #expect(!header.soundButton.isHidden)
        let english = try #require(QuickViewSoundTrack.languageName("en"))
        #expect(header.soundButton.attributedTitle.string.hasPrefix(english))
        #expect(header.soundMenu.items.map(\.state) == [.on, .off, .off])
        #expect(header.soundMenu.items.map(\.isEnabled) == [true, true, false])
        #expect(header.soundMenu.items.map(\.title) == media.sounds.map(\.menuTitle))
        header.soundMenu.performActionForItem(at: 1)
        #expect(media.playingSound == 3)
        try await settleUntil(within: Self.budget) {
            header.soundMenu.items.map(\.state) == [.off, .on, .off]
        }
        let russian = try #require(QuickViewSoundTrack.languageName("ru"))
        #expect(header.soundButton.attributedTitle.string.hasPrefix(russian))
    }

    @Test(
        "a movie with one sound has no sound button, and the next file with several brings it back"
    )
    func headerHidden() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let single = tree.root.appendingPathComponent("single.mkv")
        try await MatroskaFixtures.writeMovie(to: single)
        let view = surface(language: "en")
        let media = try await show(single, on: view)
        let header = try #require(view.headerView)
        #expect(!media.canSwitchSound)
        #expect(header.soundButton.isHidden)
        _ = try await show(try film(in: tree), on: view)
        #expect(!header.soundButton.isHidden)
    }

    @Test(
        "each sound reads as its language, codec, channels and name, and a bibliographic code is named"
    )
    func lines() throws {
        let german = try #require(QuickViewSoundTrack.languageName("de"))
        let sound = QuickViewSoundTrack(
            id: 2,
            language: "ger",
            codec: "AC-3",
            channels: 6,
            name: "Kino",
            isDecodable: true
        )
        #expect(sound.line == "\(german) · AC-3 · 5.1 · Kino")
        #expect(sound.title == german)
        #expect(sound.menuTitle == sound.line)
        let unnamed = QuickViewSoundTrack(
            id: 3,
            language: nil,
            codec: "DTS",
            channels: nil,
            name: nil,
            isDecodable: false
        )
        #expect(unnamed.title == "DTS")
        #expect(unnamed.menuTitle != unnamed.line, "an undecodable track says so")
    }

    /// Foundation names a language as it goes mid-sentence, lower-case in Russian and French, and the
    /// Russian header read "русский ⌄" (seen live 2026-11-21).
    @Test("a language's name starts with a capital, and only its first word does")
    func capitals() {
        #expect(QuickViewSoundTrack.languageName("rus", in: Locale(identifier: "ru")) == "Русский")
        #expect(
            QuickViewSoundTrack.languageName("nob", in: Locale(identifier: "fr")) == "Norvégien bokmål"
        )
        #expect(QuickViewSoundTrack.languageName("eng", in: Locale(identifier: "en")) == "English")
        #expect(QuickViewSoundTrack.languageName("und", in: Locale(identifier: "ru")) == nil)
    }

    @Test("a pick made in AVKit's own menu reaches the header, though nothing plays")
    func pickedElsewhere() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "en")
        let media = try await show(try sounds(in: tree), on: view)
        let item = try #require(media.player.currentItem)
        try await settleUntil(within: Self.budget) { item.status == .readyToPlay }
        let group = try #require(group(of: media))
        try await settleUntil(within: Self.budget) { view.headerView?.caption?.media?.playingSound == 1 }
        item.select(group.options[0], in: group)
        try await settleUntil(within: Self.budget) { view.headerView?.caption?.media?.playingSound == 0 }
        #expect(!media.isPlaying)
    }
}
