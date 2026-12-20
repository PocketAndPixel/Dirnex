import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Video tab (PLAN.md §M46 ▸ Slice 1): the words a film's details are said in, and when
/// the tab is there.
///
/// The app test target inherits the developer's language pin (docs/NOTES.md ▸ Localization), so the
/// claims about English wording are guarded by `readsEnglish`, and every other claim holds in any
/// language: codec names, sizes and ratios are the same everywhere.
@Suite("Get Info ▸ the Video tab")
@MainActor
struct FilmDetailsTextTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    /// The region's decimal separator, which the language does not set: an English app on a European
    /// region writes "15,6 Mb/s".
    private var point: String { Locale.current.decimalSeparator ?? "." }

    private func track(
        _ kind: MediaTrackDetails.Kind,
        codec: String,
        profile: String? = nil,
        level: String? = nil
    ) -> MediaTrackDetails {
        var track = MediaTrackDetails(position: 1, kind: kind, codec: codec)
        track.profile = profile
        track.level = level
        return track
    }

    // MARK: - Words

    @Test("the codec carries its profile and level the way MediaInfo writes them")
    func codecNames() {
        #expect(
            FilmDetailsText.codec(track(.video, codec: "HEVC", profile: "Main 10", level: "5.1"))
                == "HEVC Main 10@L5.1"
        )
        // An MPEG-2 level is a name, not a number.
        #expect(
            FilmDetailsText.codec(track(.video, codec: "MPEG-2", profile: "Main", level: "Main"))
                == "MPEG-2 Main@Main"
        )
        // A profile that already names the codec is not prefixed with it again.
        #expect(
            FilmDetailsText.codec(track(.audio, codec: "AAC", profile: "HE-AAC v2")) == "HE-AAC v2"
        )
        #expect(FilmDetailsText.codec(track(.audio, codec: "AAC", profile: "LC")) == "AAC LC")
        #expect(FilmDetailsText.codec(track(.subtitle, codec: "SubRip")) == "SubRip")
    }

    @Test("a picture's line has its size, its shape and its frame rate")
    func pictureSummary() {
        var picture = track(.video, codec: "HEVC", profile: "Main 10", level: "5.1")
        var video = VideoDetails(width: 3840, height: 2160)
        video.frameRate = 24000.0 / 1001
        picture.video = video
        let parts = FilmDetailsText.summary(picture).components(separatedBy: " · ")
        #expect(parts.count == 4)
        #expect(parts.first == "HEVC Main 10@L5.1")
        #expect(parts.contains("3840 × 2160"))
        #expect(parts.contains("16:9"))
        #expect(parts.last == FilmDetailsText.frameRate(24000.0 / 1001))
    }

    @Test("a shape with no usual name is said as a ratio to one")
    func unusualShape() {
        let ratio = VideoDetails(width: 1920, height: 800).aspectRatio
        let expected = 2.4.formatted(.number.precision(.fractionLength(2))) + ":1"
        #expect(ratio.map(FilmDetailsText.aspectRatio) == expected)
    }

    @Test("a sound's line has its layout and its sample rate")
    func soundSummary() {
        var sound = track(.audio, codec: "E-AC-3")
        sound.audio = AudioDetails(channels: 6, sampleRate: 48000)
        let parts = FilmDetailsText.summary(sound).components(separatedBy: " · ")
        #expect(parts.count == 3)
        #expect(parts[1] == "5.1")
        #expect(parts[2] == FilmDetailsText.sampleRate(48000))
    }

    @Test("the second line is empty for a track with nothing more to say")
    func emptyParticulars() {
        #expect(FilmDetailsText.particulars(track(.subtitle, codec: "SubRip")).isEmpty)
        #expect(FilmDetailsText.language(track(.subtitle, codec: "SubRip")).isEmpty)
    }

    @Test("flags come in the order a player weighs them")
    func flagOrder() {
        var subtitle = track(.subtitle, codec: "SubRip")
        subtitle.isEnabled = false
        subtitle.isDefault = true
        subtitle.isForced = true
        subtitle.isHearingImpaired = true
        let flags = FilmDetailsText.flags(subtitle)
        #expect(flags.count == 4)
        #expect(Set(flags).count == 4)
        if readsEnglish {
            #expect(flags == ["Disabled", "Default", "Forced", "For the hard of hearing"])
        }
    }

    @Test("a picture's second line has its depth, its range and its rate")
    func pictureParticulars() {
        var picture = track(.video, codec: "HEVC")
        var video = VideoDetails(width: 64, height: 36)
        video.bitDepth = 10
        video.dynamicRange = .perceptualQuantizer
        video.scan = .interlaced
        picture.video = video
        picture.bitRate = 15_600_000
        picture.isDefault = true
        let parts = FilmDetailsText.particulars(picture).components(separatedBy: " · ")
        #expect(parts.count == 5)
        #expect(parts[1] == "HDR (PQ)")
        if readsEnglish {
            #expect(parts == ["10-bit", "HDR (PQ)", "Interlaced", "15\(point)6 Mb/s", "Default"])
        }
    }

    @Test("rates, ranges and durations")
    func numbers() {
        #expect(FilmDetailsText.duration(5025) == "1:23:45")
        #expect(FilmDetailsText.duration(89.6) == "0:01:30")
        #expect(FilmDetailsText.dynamicRange(.hybridLogGamma) == "HDR (HLG)")
        #expect(FilmDetailsText.dynamicRange(.dolbyVision(profile: nil)) == "Dolby Vision")
        #expect(FilmDetailsText.dynamicRange(.dolbyVision(profile: 8)).contains("8"))
        #expect(FilmDetailsText.bitRate(640_000).contains("640"))
        // A subtitle track's few bits a second are not rounded away to "0 kb/s".
        #expect(FilmDetailsText.bitRate(11).hasPrefix("11"))
        #expect(FilmDetailsText.bitRate(999).hasPrefix("999"))
        if readsEnglish {
            #expect(FilmDetailsText.bitRate(640_000) == "640 kb/s")
            #expect(FilmDetailsText.bitRate(11) == "11 bit/s")
            #expect(FilmDetailsText.bitRate(15_600_000) == "15\(point)6 Mb/s")
            #expect(FilmDetailsText.frameRate(25) == "25 fps")
            #expect(FilmDetailsText.frameRate(24000.0 / 1001) == "23\(point)976 fps")
            #expect(FilmDetailsText.sampleRate(44100) == "44\(point)1 kHz")
        }
    }

    // MARK: - The tab

    private static let fixture = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures/MP4/lavf-hevc-hdr.mp4")

    private func controller(for url: URL) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        return try AttributesController(snapshot: AttributesSnapshot.read(entry))
    }

    private func tabView(of controller: AttributesController) throws -> NSTabView {
        var queue = [controller.view]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let tabs = view as? NSTabView { return tabs }
            queue += view.subviews
        }
        throw CocoaError(.featureUnsupported)
    }

    @Test("a film gets a fifth tab, last, so ⌘1 to ⌘4 still pick the other four")
    func filmTabIsLast() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "FilmTab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appending(path: "clip.mp4")
        try FileManager.default.copyItem(at: Self.fixture, to: film)

        let controller = try controller(for: film)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        #expect(tabs.tabViewItems.last?.label == FilmDetailsText.kind(.video))

        // The tracks arrive once the headers are read, off the main thread.
        for _ in 0..<200 where controller.mediaTrackTable == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let table = try #require(controller.mediaTrackTable)
        #expect(table.tracks.map(\.kind) == [.video, .audio, .audio])
    }

    @Test("anything else keeps four tabs: another name, a folder named like a film, a damaged film")
    func noFilmTab() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "FilmTab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = folder.appending(path: "notes.txt")
        try FileManager.default.copyItem(at: Self.fixture, to: text)
        let bundle = folder.appending(path: "Library.mkv")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)

        #expect(try tabView(of: controller(for: text)).numberOfTabViewItems == 4)
        #expect(try tabView(of: controller(for: bundle)).numberOfTabViewItems == 4)
        #expect(try !controller(for: text).offersFilmTab)
        #expect(try !controller(for: bundle).offersFilmTab)
    }

    @Test("a file the name promised and the bytes do not deliver says so in the tab")
    func damagedFilm() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "FilmTab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appending(path: "broken.mkv")
        try Data("not a film at all".utf8).write(to: film)

        let controller = try controller(for: film)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        let container = try #require(tabs.tabViewItems.last?.view)
        let failure = String(
            localized: "Couldn’t read this film’s tracks.",
            comment: "Get Info's Video tab, when the file is damaged or not the film its name says."
        )
        func texts(in view: NSView) -> [String] {
            ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts)
        }
        for _ in 0..<200 where !texts(in: container).contains(failure) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(texts(in: container).contains(failure))
        #expect(controller.mediaTrackTable == nil)
    }
}
