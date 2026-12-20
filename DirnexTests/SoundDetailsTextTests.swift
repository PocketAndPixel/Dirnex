import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's Audio tab (PLAN.md §M46 ▸ Slice 2): the rows a song's tags are laid out in, its sound's
/// line, and when the tab is there.
///
/// The app test target inherits the developer's language pin (docs/NOTES.md ▸ Localization), so the
/// claims about English captions are guarded by `readsEnglish`, and every other claim holds in any
/// language: the values are the file's own.
@Suite("Get Info ▸ the Audio tab")
@MainActor
struct SoundDetailsTextTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    // MARK: - Words

    @Test("the tags' rows come in a music library's order, and what the file does not say has none")
    func fields() {
        var tags = MediaTags()
        tags.title = "Name"
        tags.artist = "Someone"
        tags.trackNumber = 3
        tags.trackCount = 12
        tags.discCount = 2
        tags.genre = "Ambient"
        tags.publisher = "Example Records"
        let fields = SoundDetailsText.fields(tags)
        #expect(fields.map(\.value) == ["Name", "Someone", "3 / 12", "Ambient", "Example Records"])
        #expect(Set(fields.map(\.label)).count == 5)
        if readsEnglish {
            #expect(fields.map(\.label) == ["Title:", "Artist:", "Track:", "Genre:", "Publisher:"])
        }
        #expect(SoundDetailsText.fields(MediaTags()).isEmpty)
    }

    @Test("a track or a disc is written as a tag writes it, and a count alone says nothing")
    func positions() {
        #expect(SoundDetailsText.position(3, of: 12) == "3 / 12")
        #expect(SoundDetailsText.position(7, of: nil) == "7")
        #expect(SoundDetailsText.position(nil, of: 9) == nil)
    }

    @Test("the sound's line has its codec, shape, depth and rate, and says when the rate varies")
    func soundLine() {
        var flac = MediaTrackDetails(position: 1, kind: .audio, codec: "FLAC")
        flac.audio = AudioDetails(channels: 2, sampleRate: 48000, bitDepth: 24)
        flac.bitRate = 1_234_000
        let parts = SoundDetailsText.sound(flac).components(separatedBy: " · ")
        #expect(parts == [
            "FLAC", "2.0", FilmDetailsText.sampleRate(48000), FilmDetailsText.bitDepth(24),
            FilmDetailsText.bitRate(1_234_000)
        ])

        var mp3 = MediaTrackDetails(position: 1, kind: .audio, codec: "MP3")
        mp3.audio = AudioDetails(channels: 2, sampleRate: 44100)
        mp3.bitRate = 245_000
        mp3.isVariableBitRate = false
        #expect(SoundDetailsText.sound(mp3).components(separatedBy: " · ").count == 4)
        mp3.isVariableBitRate = true
        let variable = SoundDetailsText.sound(mp3).components(separatedBy: " · ")
        #expect(variable.count == 5)
        if readsEnglish { #expect(variable.last == "Variable rate") }
    }

    @Test("a value with line breaks is one line in its row")
    func oneLine() {
        #expect(
            SoundDetailsText.oneLine("First line\r\n  second\n\nthird ") == "First line second third"
        )
        #expect(SoundDetailsText.oneLine("plain") == "plain")
    }

    @Test("the front cover is shown before any other picture")
    func coverChoice() {
        let other = MediaPicture(type: 0, mimeType: "image/jpeg", location: 0..<10)
        let front = MediaPicture(
            type: MediaPicture.frontCover,
            mimeType: "image/png",
            location: 10..<20
        )
        func tags(_ pictures: [MediaPicture]) -> MediaTags {
            var tags = MediaTags()
            tags.pictures = pictures
            return tags
        }
        #expect(SoundDetailsText.cover(tags([other, front])) == front)
        #expect(SoundDetailsText.cover(tags([other])) == other)
        #expect(SoundDetailsText.cover(tags([])) == nil)
    }

    // MARK: - The tab

    private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()
        .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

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

    private func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    /// A folder of its own holding a copy of `fixture` under `name`.
    private func copy(_ fixture: String, as name: String) throws -> (folder: URL, file: URL) {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "SoundTab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try FileManager.default.copyItem(at: Self.fixtures.appending(path: fixture), to: file)
        return (folder, file)
    }

    private func waitForFields(of controller: AttributesController) async throws -> [
        SoundDetailsText.Field
    ] {
        for _ in 0..<200 where controller.soundFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.soundFields)
    }

    @Test("a FLAC file gets an Audio tab, last: its tags, its cover, and its other tags in a table")
    func flacTab() async throws {
        let (folder, song) = try copy("Sound/lavf-tagged.flac", as: "song.flac")
        defer { try? FileManager.default.removeItem(at: folder) }

        let controller = try controller(for: song)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        #expect(tabs.tabViewItems.last?.label == FilmDetailsText.kind(.audio))
        #expect(controller.offersSoundTab && !controller.offersFilmTab)

        let fields = try await waitForFields(of: controller)
        #expect(fields.map(\.value) == [
            "Третий трек", "The Example Ensemble", "Example Album", "Various Examples", "3 / 12",
            "1 / 2",
            "2024-05-17", "Chamber Music", "A. Composer", "Made for Dirnex's tests",
            "2024 Example Records"
        ])
        // A song that can be changed here has its other tags in the table that edits (Slice 14).
        #expect(controller.soundEditor?.otherTags?.tags.original == [
            MediaTagEntry(name: "ISRC", value: "XX0000000001")
        ])
        let container = try #require(tabs.tabViewItems.last?.view)
        // A song that can be changed here shows its cover in the square that takes a new one (Slice 10).
        let covers = views(in: container).compactMap { ($0 as? SoundCoverWell)?.image }
        #expect(covers.map(\.size) == [NSSize(width: 16, height: 16)])
        #expect(views(in: container).count { $0 is NSTableView } == 1)
    }

    @Test(
        "the read-only list of other tags takes no focus, so opening the tab leaves its pane at the top"
    )
    func readOnlyTable() throws {
        let table = MediaTagTableController(
            entries: [MediaTagEntry(name: "ISRC", value: "XX0000000001")]
        )
        let tables = views(in: table.makeView(width: 410)).compactMap { $0 as? NSTableView }
        #expect(tables.count == 1 && tables.allSatisfy(\.refusesFirstResponder))
    }

    @Test(
        "an MP3, an M4A, a WMA and Matroska sound get the tab too, Matroska with the title its Info gives"
    )
    func otherNames() async throws {
        for (fixture, name) in [
            ("Sound/lame-vbr.mp3", "song.mp3"), ("Sound/lavf-tagged.m4a", "song.m4a"),
            ("ASF/lavf-wmav2.wma", "song.wma"), ("Matroska/lavf-hevc-hdr.mkv", "song.mka")
        ] {
            let (folder, song) = try copy(fixture, as: name)
            defer { try? FileManager.default.removeItem(at: folder) }
            let controller = try controller(for: song)
            #expect(try tabView(of: controller).numberOfTabViewItems == 5, "\(name)")
            let values = try await waitForFields(of: controller).map(\.value)
            switch name {
            case "song.wma": #expect(values.isEmpty)
            case "song.mka": #expect(values == ["Test Pattern"])
            default: #expect(values.contains("Various Examples"), "\(name)")
            }
        }
    }

    @Test(
        "anything else keeps four tabs: a song's bytes under another name, a folder named like a song"
    )
    func noSoundTab() throws {
        let (folder, text) = try copy("Sound/lavf-tagged.flac", as: "notes.txt")
        defer { try? FileManager.default.removeItem(at: folder) }
        let bundle = folder.appending(path: "Album.flac")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: false)

        #expect(try tabView(of: controller(for: text)).numberOfTabViewItems == 4)
        #expect(try tabView(of: controller(for: bundle)).numberOfTabViewItems == 4)
        #expect(try !controller(for: bundle).offersSoundTab)
    }

    @Test("a file the name promised and the bytes do not deliver says so in the tab")
    func damagedSong() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "SoundTab-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let song = folder.appending(path: "broken.mp3")
        try Data("not a song at all".utf8).write(to: song)

        let controller = try controller(for: song)
        let tabs = try tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        let container = try #require(tabs.tabViewItems.last?.view)
        let failure = String(
            localized: "Couldn’t read this file’s tags.",
            comment: "Get Info's Audio tab, when the file is damaged or not the sound its name says."
        )
        func texts() -> [String] { views(in: container).compactMap { ($0 as? NSTextField)?.stringValue } }
        for _ in 0..<200 where !texts().contains(failure) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(texts().contains(failure))
        #expect(controller.soundFields == nil)
    }
}
