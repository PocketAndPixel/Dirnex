import AppKit
import AVFoundation
import DirnexCore
import Testing

@testable import Dirnex

/// An MP4's and a MOV's subtitles in Quick View (PLAN.md §M45 ▸ Slice 7): AVPlayer plays the film, the
/// core reads the lines, and they are drawn and picked as a Matroska film's are (`QuickViewSubtitleTests`).
///
/// The fixtures are the core's, 20 s each. `ungrouped.mp4` is laid out as four films on Oleg's share are,
/// its tracks in no alternate group: a Russian "Dub" and "VO" and an English "Original", then Russian
/// text named "Forced" and "full" and English named "full" and "SDH". The other two are FFmpeg's, in
/// groups AVFoundation lists: an English sound and a Russian one, then English text, Russian text and
/// forced Russian text.
@Suite("Quick View MP4 subtitles")
@MainActor
struct QuickViewMP4SubtitleTests {
    private enum Track {
        static let forced: UInt64 = 5
        static let russian: UInt64 = 6
        static let english: UInt64 = 7
        static let hearingImpaired: UInt64 = 8
    }

    private enum Grouped {
        static let english: UInt64 = 4
        static let russian: UInt64 = 5
        static let forced: UInt64 = 6
    }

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

    private func show(_ name: String, on view: QuickViewPreviewView) async throws -> QuickViewMediaView {
        try await show(QuickViewMediaFixtures.mp4(name), on: view)
    }

    private func ready(_ media: QuickViewMediaView) async throws -> AVPlayerItem {
        let item = try #require(media.player.currentItem)
        try await settleUntil(within: Self.budget) {
            item.status == .readyToPlay && media.mp4Subtitles?.isSettled != false
        }
        return item
    }

    /// Only ever waits for something. A full run starves the main actor for a minute (seen 2026-12-12).
    private static let budget = Duration.seconds(120)

    private func seek(_ media: QuickViewMediaView, to seconds: Double) {
        media.player.seek(
            to: CMTime(seconds: seconds, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }

    /// The text of the lines drawn.
    private func drawn(_ media: QuickViewMediaView) -> [String] {
        Self.text(media.mp4SubtitleView.cues)
    }

    private static func text(_ cues: [SubtitleCue]) -> [String] {
        cues.flatMap(\.lines).map { $0.map(\.text).joined() }
    }

    @Test(
        "it opens on the app's language's full track, else on the forced one for the sound playing"
    )
    func atOpen() async throws {
        // In German the film plays its Russian dub, the first sound, whose forced lines show.
        let expected = [("ru", Track.russian), ("en", Track.english), ("de", Track.forced)]
        for (language, expected) in expected {
            let media = try await show("ungrouped.mp4", on: surface(language: language))
            #expect(media.canShowSubtitles)
            #expect(media.showingSubtitle == expected, "in \(language)")
            media.stop()
        }
        // Its lines show with nothing picked.
        let media = try await show("ungrouped.mp4", on: surface(language: "ru"))
        _ = try await ready(media)
        seek(media, to: 2.5)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Русская строка"] }
        media.stop()
    }

    @Test("a film with one sound opens on the forced track for it where the app's language has none")
    func foreignSound() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("foreign.mp4")
        // The film without its Russian "VO" and its English sound, which leaves the dub.
        var film = try Data(contentsOf: QuickViewMediaFixtures.mp4("ungrouped.mp4"))
        for track in try tracks(in: film)[2...3] {
            film.replaceSubrange(track, with: Data("free".utf8))
        }
        try film.write(to: url)
        for (language, expected) in [("en", Track.english), ("de", Track.forced)] {
            let media = try await show(url, on: surface(language: language))
            #expect(media.sounds.isEmpty)
            #expect(media.showingSubtitle == expected, "in \(language)")
            media.stop()
        }
    }

    @Test(
        "the header lists Off and every track by its name in the file, and a pick shows it or none"
    )
    func menu() async throws {
        let view = surface(language: "ru")
        let media = try await show("ungrouped.mp4", on: view)
        let header = try #require(view.headerView)
        #expect(!header.subtitleButton.isHidden)
        #expect(media.subtitles.map(\.name) == ["Forced", "full", "full", "SDH"])
        #expect(media.subtitles.map(\.format) == Array(repeating: "Timed Text", count: 4))
        #expect(media.subtitles.map(\.language) == ["rus", "rus", "eng", "eng"])
        let items = header.subtitleMenu.items
        // Asked for an item it has not got, a menu raises, and the run then waits for good.
        try #require(items.count == 6)
        #expect(items.map(\.state) == [.off, .off, .off, .on, .off, .off])
        let russian = try #require(QuickViewSoundTrack.languageName("ru"))
        #expect(items[2].title == "\(russian) · Timed Text · Forced")
        #expect(items.map(\.isEnabled) == [true, false, true, true, true, true])
        header.subtitleMenu.performActionForItem(at: 4)
        #expect(media.showingSubtitle == Track.english)
        #expect(header.subtitleMenu.items[4].state == .on)
        header.subtitleMenu.performActionForItem(at: 0)
        #expect(media.showingSubtitle == nil)
        #expect(header.subtitleMenu.items[0].state == .on)
        media.selectSubtitle(2)
        #expect(media.showingSubtitle == nil, "a sound is no subtitle track")
        media.stop()
    }

    @Test("⌥⌘T steps through the tracks to none, and back to the first")
    func nextSubtitle() async throws {
        let view = surface(language: "ru")
        let media = try await show("ungrouped.mp4", on: view)
        var seen = [media.showingSubtitle]
        for _ in 0..<5 {
            view.selectNextMediaSubtitle()
            seen.append(media.showingSubtitle)
        }
        #expect(seen == [
            Track.russian, Track.english, Track.hearingImpaired, nil, Track.forced, Track.russian
        ])
        #expect(view.headerView?.caption?.media?.showingSubtitle == Track.russian)
        media.stop()
    }

    /// Where the type of each track's box is in `film`, in the file's order.
    private func tracks(in film: Data) throws -> [Range<Data.Index>] {
        var at = try #require(film.range(of: Data("moov".utf8))).upperBound
        var found: [Range<Data.Index>] = []
        while let next = film.range(of: Data("trak".utf8), in: at..<film.endIndex) {
            found.append(next)
            at = next.upperBound
        }
        return found
    }

    /// What was drawn in turn, and whether the film was playing at each.
    private final class Told {
        var texts: [[String]] = []
        var playing: [Bool] = []
    }

    @Test(
        "a line is drawn on the picture at a place sought while paused, and goes as the film plays"
    )
    func drawnAsTheClockMoves() async throws {
        // In a window, which AVKit waits for before it lays its overlay over the picture.
        let surface = surface(language: "ru")
        let window = NSWindow(
            contentRect: surface.frame,
            styleMask: .borderless,
            backing: .buffered,
            defer: true
        )
        window.isReleasedWhenClosed = false
        window.contentView = surface
        defer { window.contentView = nil }
        let media = try await show("ungrouped.mp4", on: surface)
        _ = try await ready(media)
        media.selectSubtitle(Track.russian)
        #expect(drawn(media).isEmpty, "nothing shows at the film's start")
        seek(media, to: 5)
        try await settleUntil(within: Self.budget) { !drawn(media).isEmpty }
        #expect(drawn(media) == ["Первая строка", "вторая курсивом"])
        let view = media.mp4SubtitleView
        #expect(!view.isHidden && view.superview === media.playerView.contentOverlayView)
        #expect(view.cues.first?.lines.last?.first?.style == .italic)
        // The film's picture is 64 × 36 in an 800 pt wide surface, so there is black above and below it.
        let picture = view.pictureRect
        #expect(abs(picture.width / picture.height - 16.0 / 9) < 0.01)
        #expect(picture.width == view.bounds.width && picture.minY > 0)
        let drawing = try #require(view.drawing)
        #expect(drawing.rect.minY >= picture.minY && drawing.rect.maxY <= picture.midY)
        // Waited for over a line that shows for 13 s rather than caught in a short one.
        let told = Told()
        let subtitles = try #require(media.mp4Subtitles)
        subtitles.onCues = { [draw = subtitles.onCues] cues in
            draw?(cues)
            told.texts.append(Self.text(cues))
            told.playing.append(media.isPlaying)
        }
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { told.texts.last == ["Долгая строка"] }
        #expect(told.playing.last == true)
        #expect(drawn(media) == ["Долгая строка"])
        media.togglePlayback()
        // Back over lines read already, and to a track picked there.
        seek(media, to: 2.5)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Русская строка"] }
        media.selectSubtitle(Track.forced)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Надпись на стене"] }
        media.selectSubtitle(nil)
        #expect(drawn(media).isEmpty && view.isHidden)
        media.stop()
    }

    @Test(
        "the next file has none of the last one's lines, and a file with no text is AVFoundation's"
    )
    func nextFile() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let plain = tree.root.appendingPathComponent("plain.mp4")
        try await QuickViewMediaFixtures.writeMovie(to: plain)
        let view = surface(language: "ru")
        let media = try await show("lavf-grouped.mp4", on: view)
        media.selectSubtitle(Grouped.russian)
        seek(media, to: 10)
        try await settleUntil(within: Self.budget) { !drawn(media).isEmpty }
        #expect(!media.player.appliesMediaSelectionCriteriaAutomatically)
        _ = try await show(plain, on: view)
        #expect(media.mp4Subtitles == nil && drawn(media).isEmpty)
        #expect(!media.canShowSubtitles && media.subtitles.isEmpty)
        #expect(view.headerView?.subtitleButton.isHidden == true)
        #expect(media.player.appliesMediaSelectionCriteriaAutomatically)
        media.stop()
    }
}

// MARK: - A file AVFoundation lists the subtitles of

extension QuickViewMP4SubtitleTests {
    private func group(_ item: AVPlayerItem) async throws -> AVMediaSelectionGroup {
        try #require(try await item.asset.loadMediaSelectionGroup(for: .legible))
    }

    /// The track AVFoundation has selected, and whether it is the whole of it rather than its forced
    /// lines.
    private func selected(in group: AVMediaSelectionGroup, of item: AVPlayerItem) -> UInt64? {
        guard let option = item.currentMediaSelection.selectedMediaOption(in: group),
              !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
        else { return nil }
        return option.trackID.map(UInt64.init)
    }

    /// Whether AVFoundation would draw the track selected.
    private func avFoundationDraws(_ item: AVPlayerItem) -> Bool {
        !item.outputs.contains { ($0 as? AVPlayerItemLegibleOutput)?.suppressesPlayerRendering == true }
    }

    @Test(
        "FFmpeg's files show the same lines, with AVFoundation on the same track and drawing nothing",
        arguments: ["lavf-grouped.mp4", "lavf-text.mov"]
    )
    func grouped(name: String) async throws {
        let view = surface(language: "ru")
        let media = try await show(name, on: view)
        #expect(media.subtitles.map(\.id) == [Grouped.english, Grouped.russian, Grouped.forced])
        #expect(media.subtitles.map(\.name) == ["Full", nil, nil], "\(media.subtitles)")
        let languages = media.subtitles.map { MediaLanguage.primary($0.language) }
        #expect(languages == ["en", "ru", "ru"], "a MOV's are Macintosh numbers AVFoundation names")
        media.selectSubtitle(Grouped.russian)
        let item = try await ready(media)
        let group = try await group(item)
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { media.player.currentTime().seconds > 0.5 }
        media.togglePlayback()
        #expect(
            media.showingSubtitle == Grouped.russian,
            "AVFoundation's own choice did not replace it"
        )
        #expect(selected(in: group, of: item) == Grouped.russian)
        #expect(!avFoundationDraws(item))
        seek(media, to: 10)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Долгая строка"] }
        // One pick straight after another: the last holds, whatever AVFoundation reports in between.
        media.selectSubtitle(Grouped.english)
        media.selectSubtitle(nil)
        media.selectSubtitle(Grouped.forced)
        try await Task.sleep(for: .milliseconds(300))
        #expect(media.showingSubtitle == Grouped.forced)
        #expect(selected(in: group, of: item) == Grouped.forced && !avFoundationDraws(item))
        media.stop()
    }

    /// What AVFoundation does by itself to the first grouped file a process opens, which in a run of the
    /// suite may be any test's: its own choice goes in before the item is ready.
    @Test(
        "a choice AVFoundation makes while the file opens is put back, and shows nothing of its own"
    )
    func settling() async throws {
        let asset = AVURLAsset(url: QuickViewMediaFixtures.mp4("lavf-grouped.mp4"))
        let file = try #require(await MP4File.load(asset))
        let opened = try #require(await QuickViewMP4Subtitles.Opened.load(asset, file: file))
        let item = AVPlayerItem(asset: asset)
        let subtitles = QuickViewMP4Subtitles(opened, of: item, sound: "eng", language: "ru")
        #expect(subtitles.showing == Grouped.russian)
        let group = try await group(item)
        let forcedLines = try #require(group.options.first {
            $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
        })
        item.select(forcedLines, in: group)
        subtitles.followSelection()
        #expect(subtitles.showing == Grouped.russian, "the item is not ready, so that is no pick")
        let player = AVPlayer()
        player.isMuted = true
        player.appliesMediaSelectionCriteriaAutomatically = false
        player.replaceCurrentItem(with: item)
        try await settleUntil(within: Self.budget) { selected(in: group, of: item) == Grouped.russian }
        #expect(item.status == .readyToPlay && subtitles.isSettled && !avFoundationDraws(item))
        // Settled, a change is a pick.
        item.select(nil, in: group)
        subtitles.followSelection()
        #expect(subtitles.showing == nil)
        subtitles.stop()
        player.replaceCurrentItem(with: nil)
    }

    @Test("a track left out of the group the others are in shows all the same")
    func outsideTheGroup() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("outside.mp4")
        var film = try Data(contentsOf: QuickViewMediaFixtures.mp4("lavf-grouped.mp4"))
        // The Russian track's header, whose group is 34 bytes into it: the fifth track, after the
        // picture, two sounds and the English text.
        let track = try tracks(in: film)[4].upperBound
        let header = try #require(film.range(of: Data("tkhd".utf8), in: track..<film.endIndex)).upperBound
        film.replaceSubrange(header + 34..<header + 36, with: Data([0, 0]))
        try film.write(to: url)
        let media = try await show(url, on: surface(language: "ru"))
        media.selectSubtitle(Grouped.russian)
        let item = try await ready(media)
        let group = try await group(item)
        #expect(!group.options.contains { $0.trackID.map(UInt64.init) == Grouped.russian })
        seek(media, to: 10)
        try await settleUntil(within: Self.budget) { drawn(media) == ["Долгая строка"] }
        try await Task.sleep(for: .milliseconds(300))
        #expect(media.showingSubtitle == Grouped.russian && selected(in: group, of: item) == nil)
        // A pick there takes over from it.
        item.select(
            group.options.first { $0.trackID.map(UInt64.init) == Grouped.english },
            in: group
        )
        try await settleUntil(within: Self.budget) { media.showingSubtitle != Grouped.russian }
        media.stop()
    }

    @Test(
        "AVFoundation's options are told apart by track, its forced lines and translations left out"
    )
    func options() async throws {
        let asset = AVURLAsset(url: QuickViewMediaFixtures.mp4("lavf-grouped.mp4"))
        let file = try #require(await MP4File.load(asset))
        let opened = try #require(await QuickViewMP4Subtitles.Opened.load(asset, file: file))
        #expect(Set(opened.options.keys) == [Grouped.english, Grouped.russian, Grouped.forced])
        #expect((opened.group?.options.count ?? 0) > 3)
        // One that is no track the core has is left out, as a translation is, which macOS does not offer
        // here: the core is given the same film without its Russian track.
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("fewer.mp4")
        var film = try Data(contentsOf: asset.url)
        try film.replaceSubrange(tracks(in: film)[4], with: Data("free".utf8))
        try film.write(to: url)
        let fewer = try #require(await MP4File.load(AVURLAsset(url: url)))
        let rest = try #require(await QuickViewMP4Subtitles.Opened.load(asset, file: fewer))
        #expect(Set(rest.options.keys) == [Grouped.english, Grouped.forced])
    }

    @Test(
        "a pick made in AVKit's own menu shows that track here, and what is no track is left to it"
    )
    func pickedElsewhere() async throws {
        let view = surface(language: "en")
        let media = try await show("lavf-grouped.mp4", on: view)
        #expect(media.showingSubtitle == Grouped.english)
        let item = try await ready(media)
        let group = try await group(item)
        func option(_ id: UInt64, forcedOnly: Bool = false) throws -> AVMediaSelectionOption {
            try #require(group.options.first {
                $0.trackID.map(UInt64.init) == id && !$0.mediaSubTypes.isEmpty
                    && $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) == forcedOnly
            })
        }
        item.select(try option(Grouped.russian), in: group)
        try await settleUntil(within: Self.budget) { media.showingSubtitle == Grouped.russian }
        #expect(!avFoundationDraws(item))
        try await settleUntil(within: Self.budget) {
            view.headerView?.caption?.media?.showingSubtitle == Grouped.russian
        }
        // The English track's forced lines alone, which the core does not tell from the rest.
        item.select(try option(Grouped.english, forcedOnly: true), in: group)
        try await settleUntil(within: Self.budget) { media.showingSubtitle == nil }
        #expect(avFoundationDraws(item))
        media.selectSubtitle(Grouped.english)
        #expect(!avFoundationDraws(item) && selected(in: group, of: item) == Grouped.english)
        item.select(nil, in: group)
        try await settleUntil(within: Self.budget) { media.showingSubtitle == nil }
        #expect(!avFoundationDraws(item))
        media.stop()
    }
}

// MARK: - Reading

extension QuickViewMP4SubtitleTests {
    private static let second: Int64 = 1_000_000_000

    @Test("lines are read ahead of the clock, and from wherever it goes")
    func readAhead() async throws {
        let file = try MP4File(
            source: try FileByteSource(url: QuickViewMediaFixtures.mp4("ungrouped.mp4"))
        )
        // The Russian track's lines show at 1 to 3 s, 4 to 6 and 7 to 20, read two seconds ahead.
        let feed = MP4SubtitleFeed(file: file, tracks: file.subtitles, lead: 2 * Self.second)
        #expect(feed.showing(track: Track.russian, at: 10 * Self.second).isEmpty, "none read yet")
        try await settleUntil(within: Self.budget) { feed.count(track: Track.russian) == 1 }
        #expect(
            Self.text(feed.showing(track: Track.russian, at: 10 * Self.second)) == ["Долгая строка"]
        )
        // Back before what was read.
        _ = feed.showing(track: Track.russian, at: 2 * Self.second)
        try await settleUntil(within: Self.budget) { feed.count(track: Track.russian) == 2 }
        // Inside the stretch asked for, up to 4 s, and near its end: the line at 4 s is read before it
        // shows.
        _ = feed.showing(track: Track.russian, at: 7 * Self.second / 2)
        try await settleUntil(within: Self.budget) { feed.count(track: Track.russian) == 3 }
        // Another track, at a time already asked for in this one.
        _ = feed.showing(track: Track.forced, at: 7 * Self.second / 2)
        try await settleUntil(within: Self.budget) { feed.count(track: Track.forced) == 1 }
    }

    @Test("only a file with text or several sounds is read by the core as well")
    func readTwice() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        for (languages, isRead) in [(["eng"], false), (["eng", "rus"], true)] {
            let url = tree.root.appendingPathComponent("\(languages.count).mp4")
            try await QuickViewMediaFixtures.writeSounds(
                to: url,
                languages: languages,
                grouped: true
            )
            let file = await MP4File.load(AVURLAsset(url: url))
            #expect((file != nil) == isRead, "\(languages)")
        }
        let film = AVURLAsset(url: QuickViewMediaFixtures.mp4("ungrouped.mp4"))
        #expect(await MP4File.load(film)?.subtitles.count == 4)
    }
}
