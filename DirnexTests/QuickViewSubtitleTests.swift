import AppKit
import AVFoundation
import DirnexCore
import Testing

@testable import Dirnex

/// A Matroska movie's subtitles in Quick View (PLAN.md §M45 ▸ Slice 4): the track that shows as it
/// opens, the header's menu with Off, ⌥⌘T stepping, and the cues drawn over the picture as the clock
/// moves, paused or playing.
///
/// Each test sets the media view's language rather than reading the app's, for the reason
/// `QuickViewSoundTrackTests` gives.
@Suite("Quick View subtitles")
@MainActor
struct QuickViewSubtitleTests {
    private typealias Cue = MatroskaFixtures.Cue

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

    private func show(_ url: URL, on view: QuickViewPreviewView) async throws -> QuickViewMediaView {
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
        return try #require(view.mediaView)
    }

    private static let budget = Duration.seconds(60)

    /// An English film, its sounds numbered from 2, then four subtitle tracks: an English SubRip one
    /// forced by its name, a full Russian SubRip one, a full English ASS one, and a Russian VobSub one,
    /// which cannot show. The Russian track's second line shows from 2 s to `secondEnd`. `late` puts
    /// one more Russian line near the end of a six-second film.
    private func film(
        in tree: TempDirectory,
        seconds: Int = 3,
        sounds: [MatroskaFixtures.Sound] = [
            MatroskaFixtures.Sound(codecID: "A_AAC", language: "eng")
        ],
        late: Bool = false,
        secondEnd: Int = 4000
    ) async throws -> URL {
        let url = tree.root.appendingPathComponent("film.mkv")
        var russian = [Cue(200, 1800, "<i>Русская</i> строка"), Cue(2000, secondEnd, "Вторая")]
        if late { russian.append(Cue(5000, 5800, "Поздняя")) }
        try await MatroskaFixtures.writeFilm(to: url, seconds: seconds, sounds: sounds, subtitles: [
            MatroskaFixtures.Subtitle(
                codecID: "S_TEXT/UTF8", language: "eng", name: "Forced",
                cues: [Cue(200, 1800, "Forced line")]
            ),
            MatroskaFixtures.Subtitle(
                codecID: "S_TEXT/UTF8",
                language: "rus",
                name: "Full",
                cues: russian
            ),
            MatroskaFixtures.Subtitle(
                codecID: "S_TEXT/ASS", language: "eng", name: "Full",
                cues: [Cue(200, 1800, "0,0,Default,,0,0,0,,{\\b1}Bold{\\b0} ASS")]
            ),
            MatroskaFixtures.Subtitle(codecID: "S_VOBSUB", language: "rus")
        ])
        return url
    }

    /// The text of the cues drawn, a line each.
    private func drawn(_ media: QuickViewMediaView) -> [String] {
        media.sampleBufferView.subtitleView.cues.flatMap(\.lines).map { $0.map(\.text).joined() }
    }

    /// The film's subtitle tracks by number, after its one sound.
    private enum Track {
        static let forced: UInt64 = 3
        static let russian: UInt64 = 4
        static let ass: UInt64 = 5
    }

    @Test("it opens on the app's language's full subtitles, else on the forced track for its sound")
    func atOpen() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try await film(in: tree)
        let expected = ["ru": Track.russian, "en": Track.ass, "de": Track.forced]
        for (language, expected) in expected.sorted(by: { $0.key < $1.key }) {
            let media = try await show(url, on: surface(language: language))
            #expect(media.canShowSubtitles)
            #expect(media.showingSubtitle == expected, "in \(language)")
            media.stop()
        }
        // With nothing in the app's language and no forced track, none shows.
        let plain = tree.root.appendingPathComponent("plain.mkv")
        try await MatroskaFixtures.writeFilm(
            to: plain,
            sounds: [MatroskaFixtures.Sound(codecID: "A_AAC", language: "eng")],
            subtitles: [MatroskaFixtures.Subtitle(codecID: "S_TEXT/UTF8", language: "rus")]
        )
        let media = try await show(plain, on: surface(language: "en"))
        #expect(media.canShowSubtitles && media.showingSubtitle == nil)
        media.stop()
    }

    @Test("the header lists Off and every track, the VobSub one greyed, and a pick shows it or none")
    func menu() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "en")
        let media = try await show(try film(in: tree), on: view)
        let header = try #require(view.headerView)
        #expect(!header.subtitleButton.isHidden)
        #expect(header.caption?.media?.subtitles.map(\.canShow) == [true, true, true, false])
        let items = header.subtitleMenu.items
        // Required, not expected: a menu's items are an `NSArray`, which raises for an item it has not
        // got. Seen 2026-12-17 with the film still opening past the budget: the exception unwound
        // through this task, and the host crashed a moment later.
        try #require(items.count == 6)
        #expect(items[0].title == QuickViewHeaderView.subtitlesOff && items[1].isSeparatorItem)
        #expect(items.map(\.state) == [.off, .off, .off, .off, .on, .off])
        #expect(items[5].title.contains("VobSub") && !items[5].isEnabled)
        #expect(items[2].title.contains("SubRip") && items[2].title.contains("Forced"))
        header.subtitleMenu.performActionForItem(at: 0)
        #expect(media.showingSubtitle == nil)
        #expect(header.subtitleMenu.items.first?.state == .on)
        #expect(
            header.subtitleButton.attributedTitle.string.hasPrefix(QuickViewHeaderView.subtitlesOff)
        )
        header.subtitleMenu.performActionForItem(at: 2)
        #expect(media.showingSubtitle == Track.forced)
        media.stop()
    }

    @Test(
        "⌥⌘T steps through the tracks that show, past the VobSub one, to none, and back to the first"
    )
    func nextSubtitle() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let view = surface(language: "ru")
        let media = try await show(try film(in: tree), on: view)
        var seen = [media.showingSubtitle]
        for _ in 0..<4 {
            view.selectNextMediaSubtitle()
            seen.append(media.showingSubtitle)
        }
        #expect(seen == [Track.russian, Track.ass, nil, Track.forced, Track.russian])
        #expect(
            CommandBinding.selector(for: "view.quickViewNextSubtitle")
                == #selector(BrowserWindowController.nextQuickViewSubtitle(_:))
        )
        media.stop()
    }

    /// What the player told the overlay, in order: each change of the cues showing, as their text.
    private final class Told {
        var texts: [[String]] = []
        /// Whether the film was playing at each.
        var playing: [Bool] = []
    }

    @Test("a cue is drawn at a place sought while paused, and the next as the film plays")
    func drawnAsTheClockMoves() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        // The second line shows from 2 s to the end of a 20 s film, so playing passes through it for 18 s.
        let url = try await film(in: tree, seconds: 20, secondEnd: 60000)
        let media = try await show(url, on: surface(language: "ru"))
        let player = try #require(media.sampleBufferPlayer)
        player.seek(to: 0.5)
        try await settleUntil(within: Self.budget) { !media.sampleBufferView.subtitleView.cues.isEmpty }
        #expect(drawn(media) == ["Русская строка"])
        let subtitles = media.sampleBufferView.subtitleView
        #expect(!subtitles.isHidden)
        #expect(subtitles.cues.first?.lines.first?.first == SubtitleRun("Русская", .italic))
        let drawing = try #require(subtitles.drawing)
        let font = try #require(drawing.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.fontDescriptor.symbolicTraits.contains(.italic))
        let picture = subtitles.pictureRect
        #expect(drawing.rect.minY >= picture.minY && drawing.rect.maxY <= picture.midY)
        #expect(abs(drawing.rect.midX - picture.midX) < 1)
        // Waited for over a long line rather than caught in a short one: with the suite's tests in
        // parallel the main run loop has gone 4.5 s without a turn for the player's timer.
        let told = Told()
        player.onSubtitles = { [draw = player.onSubtitles] cues in
            draw?(cues)
            told.texts.append(cues.flatMap(\.lines).map { $0.map(\.text).joined() })
            told.playing.append(player.isPlaying)
        }
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { told.texts.last == ["Вторая"] }
        #expect(told.playing.last == true, "told while playing, at \(player.currentSeconds) s")
        #expect(drawn(media) == ["Вторая"], "the first line left as the clock passed its end")
        #expect(!subtitles.isHidden)
        media.stop()
    }

    @Test("Off draws nothing, and a track picked mid-film shows the cue already on screen")
    func offAndPick() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let media = try await show(try film(in: tree), on: surface(language: "ru"))
        let player = try #require(media.sampleBufferPlayer)
        player.seek(to: 0.5)
        try await settleUntil(within: Self.budget) { !drawn(media).isEmpty }
        media.selectSubtitle(nil)
        #expect(drawn(media).isEmpty)
        media.selectSubtitle(Track.ass)
        #expect(drawn(media) == ["Bold ASS"], "read with the Russian track's, before the pick")
        media.stop()
    }

    @Test("after a switch of sound, cues are still read: the demuxer made for it reads them too")
    func soundSwitch() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let sounds = [
            MatroskaFixtures.Sound(codecID: "A_AAC", language: "eng", isDefault: true),
            MatroskaFixtures.Sound(codecID: "A_OPUS", language: "ger")
        ]
        let media = try await show(
            try film(in: tree, seconds: 6, sounds: sounds, late: true),
            on: surface(language: "ru")
        )
        let player = try #require(media.sampleBufferPlayer)
        #expect(media.showingSubtitle == 5, "the Russian track, numbered after two sounds")
        // The demuxer a switch makes reads the text tracks beside the picture and the new sound.
        var switched = try #require(player.preparation.makeDemuxer(3))
        _ = try switched.next(track: 1)
        #expect(switched.takeRead(track: 5).map(\.time) == [200_000_000])
        media.selectSound(3)
        player.seek(to: 5.2)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Поздняя"] }
        media.stop()
    }

    @Test("a film with no sound shows its forced lines: cues are read beside the picture too")
    func silent() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("silent.mkv")
        try await MatroskaFixtures.writeFilm(to: url, seconds: 3, sounds: [], subtitles: [
            MatroskaFixtures.Subtitle(
                codecID: "S_TEXT/UTF8", language: "eng", isForced: true,
                cues: [Cue(200, 1800, "Silent line")]
            )
        ])
        let media = try await show(url, on: surface(language: "en"))
        #expect(
            media.showingSubtitle == 2,
            "forced by its flag, in the app's language with no sound to go by"
        )
        try #require(media.sampleBufferPlayer).seek(to: 0.5)
        try await settleUntil(within: Self.budget) { !drawn(media).isEmpty }
        #expect(drawn(media) == ["Silent line"])
        media.stop()
    }

    @Test("a movie AVFoundation plays offers no subtitles, and the header shows no button")
    func avFoundation() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("movie.mp4")
        try await QuickViewMediaFixtures.writeMovie(to: url, seconds: 1)
        let view = surface(language: "en")
        let media = try await show(url, on: view)
        #expect(media.sampleBufferPlayer == nil && !media.canShowSubtitles)
        #expect(view.headerView?.subtitleButton.isHidden == true)
        media.stop()
    }

    @Test("the lines sit near the bottom of the picture, not of the view, sized by its height")
    func geometry() throws {
        let view = QuickViewSubtitleView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.pictureSize = CGSize(width: 1920, height: 800)
        view.show(
            [SubtitleCue(start: 0, end: 1, lines: [[SubtitleRun("One")], [SubtitleRun("Two")]])]
        )
        let picture = view.pictureRect
        #expect(abs(picture.height - 333.33) < 0.1 && abs(picture.minY - 133.33) < 0.1)
        let drawing = try #require(view.drawing)
        #expect(drawing.rect.minY >= picture.minY && drawing.rect.minY < picture.minY + 30)
        #expect(drawing.text.string == "One\nTwo")
        let font = try #require(drawing.text.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        #expect(font.pointSize == QuickViewSubtitleView.fontSize(forPictureHeight: picture.height))
        #expect(QuickViewSubtitleView.fontSize(forPictureHeight: 100) == 12)
        #expect(view.hitTest(NSPoint(x: 400, y: 150)) == nil)
        view.show([])
        #expect(view.isHidden && view.drawing == nil)
    }
}
