import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// A Matroska movie's subtitles after a seek, and how they are drawn (PLAN.md §M45 ▸ Slice 5): a seek
/// shows the line already on screen when it began before the key picture reading starts from, and the
/// letters are white, not greyed by their own shadow.
@Suite("Quick View subtitles after a seek")
@MainActor
struct QuickViewSubtitleSeekTests {
    private typealias Cue = MatroskaFixtures.Cue
    private static let budget = Duration.seconds(60)

    private func show(_ url: URL) async throws -> QuickViewMediaView {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        view.ensureMediaView().soundLanguage = "ru"
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
        return try #require(view.mediaView)
    }

    @Test("a seek while paused into a line that began a cluster earlier draws it")
    func pausedSeekIntoALine() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("film.mkv")
        // Two key pictures a second and a cluster a second: a seek to 24.2 s reads from the cluster at
        // 24 s, and the long line lies in the one at 22 s. With no sound, the feed reads 9 s ahead at
        // open; with the test's silent AAC it read all 30 s.
        try await MatroskaFixtures.writeFilm(
            to: url,
            seconds: 30,
            sounds: [],
            subtitles: [MatroskaFixtures.Subtitle(
                codecID: "S_TEXT/UTF8",
                language: "rus",
                isForced: true,
                cues: [Cue(22200, 25500, "Долгая строка"), Cue(24600, 24900, "Следующая")]
            )],
            indexed: true
        )
        let media = try await show(url)
        let player = try #require(media.sampleBufferPlayer)
        try #require(media.showingSubtitle == 2)
        try #require(player.subtitleCues.count(track: 2) == 0, "nothing read that far at open")
        player.seek(to: 24.2)
        // The cluster at 24 s brings the next line; the long one comes with the seek, or never.
        try await settleUntil(within: Self.budget) { player.subtitleCues.count(track: 2) >= 1 }
        #expect(player.subtitleCues.count(track: 2) == 2)
        player.refreshSubtitles()
        let drawn = media.sampleBufferView.subtitleView.cues.flatMap(\.lines).map { $0.map(\.text).joined(
        ) }
        #expect(drawn == ["Долгая строка"], "at \(player.currentSeconds) s")
        media.stop()
    }

    @Test("the letters are white over their outline, and the outline lies under them")
    func whiteLetters() throws {
        let view = QuickViewSubtitleView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
        view.show(
            [
                SubtitleCue(
                    start: 0,
                    end: 1,
                    lines: [[SubtitleRun("The kettle sings on the stove.")]]
                )
            ]
        )
        let drawing = try #require(view.drawing)
        #expect(drawing.outline.string == drawing.text.string)
        #expect(drawing.text.attribute(.shadow, at: 0, effectiveRange: nil) == nil)
        #expect(drawing.outline.attribute(.shadow, at: 0, effectiveRange: nil) != nil)
        // Only the line's strip, read as bytes: a pixel at a time over the whole view held the main
        // thread for seconds, which the suite's timed tests running beside it could not afford.
        let strip = drawing.rect.insetBy(dx: -16, dy: -16).intersection(view.bounds).integral
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: strip))
        view.cacheDisplay(in: strip, to: bitmap)
        let data = try #require(bitmap.bitmapData)
        try #require(bitmap.bitsPerSample == 8 && bitmap.samplesPerPixel == 4 && !bitmap.isPlanar)
        let alphaAt = bitmap.bitmapFormat.contains(.alphaFirst) ? 0 : 3
        let colorAt = alphaAt == 0 ? 1 : 0
        var drawn = 0
        var white = 0
        var black = 0
        for y in 0..<bitmap.pixelsHigh {
            let row = data + y * bitmap.bytesPerRow
            for x in 0..<bitmap.pixelsWide {
                let pixel = row + x * 4
                let alpha = pixel[alphaAt]
                guard alpha > 5 else { continue }
                drawn += 1
                guard alpha > 250 else { continue }
                let channels = [pixel[colorAt], pixel[colorAt + 1], pixel[colorAt + 2]]
                if channels.min()! > 250 { white += 1 }
                if channels.max()! < 5 { black += 1 }
            }
        }
        // Drawn in one go, a shadowed outline left no pixel of the line pure white.
        #expect(drawn > 0 && white * 6 > drawn, "\(white) white of \(drawn) drawn")
        #expect(black * 10 > drawn, "\(black) black of \(drawn) drawn: the outline")
    }
}
