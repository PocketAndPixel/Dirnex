import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// A Matroska movie's PGS subtitles in Quick View (PLAN.md §M45 ▸ Slice 8): pictures drawn where the disc
/// put them, each until the next display set, whatever a seek passed over on its way.
///
/// The films are silent, with a key picture every half second: the feed then reads a few seconds ahead
/// rather than the whole film, so a seek lands where nothing has been read.
@Suite("Quick View picture subtitles")
@MainActor
struct QuickViewPictureSubtitleTests {
    private typealias Cue = MatroskaFixtures.Cue
    private typealias Picture = MatroskaFixtures.Picture
    private static let budget = Duration.seconds(60)
    private static let pgs: UInt64 = 2
    private static let red: [UInt8] = [63, 240, 102]

    /// A film on screen.
    private struct Shown {
        let view: QuickViewPreviewView
        let media: QuickViewMediaView
        let player: SampleBufferPlayer
    }

    private func show(_ url: URL, picks: QuickViewTrackPicksStore? = nil) async throws -> Shown {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        if let picks { view.trackPicks = picks }
        view.ensureMediaView().soundLanguage = "ru"
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
        let media = try #require(view.mediaView)
        return Shown(view: view, media: media, player: try #require(media.sampleBufferPlayer))
    }

    /// Thirty seconds: a PGS track with `pictures`, and, with `text`, a SubRip track of both its lines
    /// before it.
    private func film(
        in tree: TempDirectory,
        _ name: String = "film.mkv",
        text: [Cue] = [],
        pictures: [Picture]
    ) async throws -> URL {
        let url = tree.root.appendingPathComponent(name)
        var subtitles = [
            MatroskaFixtures.Subtitle(codecID: "S_HDMV/PGS", language: "rus", pictures: pictures)
        ]
        if !text.isEmpty {
            subtitles.append(
                MatroskaFixtures.Subtitle(codecID: "S_TEXT/UTF8", language: "rus", cues: text)
            )
        }
        try await MatroskaFixtures.writeFilm(
            to: url,
            seconds: 30,
            sounds: [],
            subtitles: subtitles,
            indexed: true
        )
        return url
    }

    /// Where the picture drawn starts on the disc's frame, which tells it from the others.
    private func drawn(_ media: QuickViewMediaView) -> [Int] {
        media.sampleBufferView.subtitleView.cues.compactMap(\.picture).flatMap(\.parts).map(\.x)
    }

    /// Once `player` has shown what there is at the place a seek went.
    private func settled(_ player: SampleBufferPlayer) async throws {
        try await settleUntil(within: Self.budget) {
            !player.isSeeking && player.subtitleCues.showing(
                track: Self.pgs,
                at: player.currentSeconds
            ) != nil
        }
        player.refreshSubtitles()
    }

    /// Red, green, blue and opacity of what `view` draws at `point`, drawn in sRGB: the bitmap AppKit caches a
    /// view in is in the display's colours, which shifted them.
    private func pixel(of view: NSView, at point: NSPoint) throws -> [UInt8] {
        let (width, height) = (Int(view.bounds.width), Int(view.bounds.height))
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        view.displayIgnoringOpacity(
            view.bounds,
            in: NSGraphicsContext(cgContext: context, flipped: false)
        )
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let at = (height - 1 - Int(point.y)) * width * 4 + Int(point.x) * 4
        return (0..<4).map { bytes[at + $0] }
    }

    @Test(
        "a film opens on its PGS track, and the picture is drawn in its colour where the disc put it"
    )
    func drawn() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(
            try film(in: tree, pictures: [Picture(start: 0, end: 2000, color: Self.red)])
        )
        #expect(shown.media.canShowSubtitles)
        #expect(shown.media.showingSubtitle == Self.pgs)
        #expect(shown.view.headerView?.caption?.media?.subtitles.map(\.canShow) == [true])
        try await settled(shown.player)
        #expect(drawn(shown.media) == [480])
        let subtitles = shown.media.sampleBufferView.subtitleView
        #expect(!subtitles.isHidden)
        #expect(subtitles.drawing == nil, "no text")
        #expect(!subtitles.isAccessibilityElement(), "nothing to read out")
        // The film is square, so the disc's wide frame is as high as it and stands past it on both sides.
        let picture = subtitles.pictureRect
        let rect = try #require(subtitles.pictureDrawings.first?.rect)
        let height = picture.height * 90 / 1080
        let top = picture.maxY - picture.height * 900 / 1080
        #expect(abs(rect.midX - picture.midX) < 0.01)
        #expect(abs(rect.height - height) < 0.01)
        #expect(abs(rect.maxY - top) < 0.01)
        #expect(
            try pixel(of: subtitles, at: NSPoint(x: rect.midX, y: rect.midY)) == [255, 1, 0, 255]
        )
        #expect(
            try pixel(of: subtitles, at: NSPoint(x: rect.midX, y: rect.maxY + 6)) == [0, 0, 0, 0]
        )
        shown.media.stop()
    }

    @Test("a paused seek shows the picture that began clusters before, and none after it is cleared")
    func pausedSeeks() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(try film(in: tree, pictures: [
            Picture(start: 100, end: 600, x: 1),
            Picture(start: 18200, end: 25500, x: 2),
            Picture(start: 27300, end: 27600, x: 3)
        ]))
        let player = shown.player
        try await settled(player)
        try #require(
            player.subtitleCues.pictures.count(track: Self.pgs) == 2,
            "read a few seconds ahead"
        )
        for (place, expected) in [
            (24.2, [2]),
            (18.1, []),
            (25.6, []),
            (27.4, [3]),
            (0.3, [1]),
            (29.9, [])
        ] {
            player.seek(to: place)
            try await settled(player)
            #expect(drawn(shown.media) == expected, "at \(place) s")
        }
        shown.media.stop()
    }

    @Test("a seek back to an earlier line goes from one to the other, with nothing between")
    func fromLineToLine() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(try film(in: tree, pictures: [
            Picture(start: 2200, end: 13000, x: 4),
            Picture(start: 14000, end: 28000, x: 5)
        ]))
        let player = shown.player
        // Nothing to slow the check down, so that it comes before the feed has made the seek.
        player.onChange = nil
        for _ in 0..<5 {
            for (place, expected) in [(20.0, 5), (8, 4)] {
                player.seek(to: place)
                player.refreshSubtitles()
                #expect(!drawn(shown.media).isEmpty || expected == 5, "on its way to \(place) s")
                try await settled(player)
                #expect(drawn(shown.media) == [expected])
            }
        }
        shown.media.stop()
    }

    @Test("a seek inside a line leaves it on screen, with no blink while the film is read again")
    func noBlink() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(
            try film(in: tree, pictures: [Picture(start: 2200, end: 28000, x: 5)])
        )
        shown.player.seek(to: 20)
        try await settled(shown.player)
        #expect(drawn(shown.media) == [5])
        var told = 0
        shown.player.onSubtitles = { _ in told += 1 }
        for place in [26.0, 12.5, 24] {
            shown.player.seek(to: place)
            shown.player.refreshSubtitles()
            #expect(drawn(shown.media) == [5], "on its way to \(place) s")
            try await settled(shown.player)
        }
        #expect(told == 0)
        shown.player.seek(to: 1)
        try await settled(shown.player)
        #expect(told == 1 && shown.player.shownCues.isEmpty, "cleared before it begins")
        shown.media.stop()
    }

    @Test("as the film plays, each picture gives way to the next, and what has passed is let go")
    func playing() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(try film(in: tree, pictures: [
            Picture(start: 0, end: 400, x: 1), Picture(start: 500, end: 900, x: 2),
            Picture(start: 1000, end: 29900, x: 3)
        ]))
        try await settled(shown.player)
        #expect(drawn(shown.media) == [1])
        shown.media.togglePlayback()
        try await settleUntil(within: Self.budget) { drawn(shown.media) == [3] }
        #expect(shown.player.isPlaying)
        try await settleUntil(within: Self.budget) {
            shown.player.subtitleCues.pictures.count(track: Self.pgs) <= 2
        }
        #expect(drawn(shown.media) == [3])
        shown.media.stop()
    }
}

// MARK: - Picked from the menu

extension QuickViewPictureSubtitleTests {
    @Test("a PGS track picked after a seek shows the picture that began clusters before it")
    func pickedMidFilm() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let shown = try await show(try film(
            in: tree,
            text: [Cue(22000, 26000, "Текст")],
            pictures: [Picture(start: 18200, end: 25500, x: 7)]
        ))
        #expect(shown.media.showingSubtitle == 3, "text before pictures")
        shown.player.seek(to: 24.2)
        try await settleUntil(within: Self.budget) {
            !shown.player.isSeeking && !shown.player.shownCues.isEmpty
        }
        #expect(drawn(shown.media).isEmpty)
        shown.view.headerView?.subtitleMenu.performActionForItem(at: 2)
        #expect(shown.media.showingSubtitle == Self.pgs)
        try await settleUntil(within: Self.budget) { drawn(shown.media) == [7] }
        #expect(shown.player.shownCues.count == 1, "the text is gone")
        shown.media.selectSubtitle(nil)
        #expect(drawn(shown.media).isEmpty && shown.media.sampleBufferView.subtitleView.isHidden)
        shown.media.stop()
    }

    @Test("a PGS track picked is picked again in the next film, over its text")
    func kept() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let store = QuickViewTrackPicksStore(defaults: nil)
        let picture = [Picture(start: 0, end: 2000)]
        let text = [Cue(0, 2000, "Текст")]
        let first = try await show(
            try film(in: tree, "1.mkv", text: text, pictures: picture),
            picks: store
        )
        #expect(first.media.showingSubtitle == 3)
        first.media.selectSubtitle(Self.pgs)
        #expect(
            store.picks.subtitle == .track(language: "ru", kind: .full, name: nil, isPicture: true)
        )
        first.media.stop()
        let second = try await show(
            try film(in: tree, "2.mkv", text: text, pictures: picture),
            picks: store
        )
        #expect(second.media.showingSubtitle == Self.pgs)
        second.media.selectSubtitle(3)
        second.media.stop()
        let third = try await show(
            try film(in: tree, "3.mkv", text: text, pictures: picture),
            picks: store
        )
        #expect(third.media.showingSubtitle == 3)
        third.media.stop()
    }
}
