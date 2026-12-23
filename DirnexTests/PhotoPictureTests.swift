import AppKit
import DirnexCore
import Foundation
import Photos
import Testing

@testable import Dirnex

/// The Photos library's own pictures in a row and a tile (PLAN.md §M47 Slice 7): what a photo is asked
/// for with, that it is PhotoKit that is asked, and what becomes of a photo with no picture yet. What
/// PhotoKit answers is checked live: a test host has no grant to the library.
@MainActor
@Suite("Photo pictures")
struct PhotoPictureTests {
    private static let row = Handoff.entry(
        VFSPath(backend: .photos, path: "/2023/2023-04/IMG_0089.HEIC")
    )

    /// The one that matters: with the network allowed, scrolling a folder of photos would download it.
    @Test("a picture is asked for with the network refused, whichever version it is")
    func networkIsRefused() {
        for version in [PHImageRequestOptionsVersion.current, .unadjusted, .original] {
            let options = PhotoKitLibrary.pictureOptions(version: version)
            #expect(!options.isNetworkAccessAllowed)
            #expect(options.isSynchronous)
            #expect(options.version == version)
        }
    }

    @Test("a photo is asked of the library, by its path there and in the screen's pixels")
    func asksTheLibrary() async throws {
        let library = StubLibrary()
        let picture = try #require(try await library.load(Self.key(side: 128)))
        #expect(picture.size == NSSize(width: 96, height: 128))
        #expect(
            library.asked == [StubLibrary.Question(path: Self.row.path, pixels: 256)]
        )
    }

    /// PhotoKit gives 64 pixels for a row's 32 (measured 2026-12-23).
    @Test("the smallest picture there is fits a row's icon")
    func fitsARow() async throws {
        let library = StubLibrary()
        library.smallest = 64
        let picture = try #require(try await library.load(Self.key(side: 16)))
        #expect(library.asked.map(\.pixels) == [32])
        #expect(picture.size == NSSize(width: 12, height: 16))
    }

    @Test("a photo's tile gets the hairline a file's does, in the light appearance alone")
    func hairline() async throws {
        let light = try #require(
            try await StubLibrary().load(Self.key(side: 128, appearance: .aqua))
        )
        let dark = try #require(
            try await StubLibrary().load(Self.key(side: 128, appearance: .darkAqua))
        )
        #expect(try Self.corner(of: light) < 255)
        #expect(try Self.corner(of: dark) == 255)
    }

    // MARK: - No picture yet

    @Test("a photo with no picture is not asked for again until the library has changed")
    func missingUntilAChange() async throws {
        let library = StubLibrary()
        library.isEmpty = true
        let key = Self.key(side: 128)
        #expect(try await library.load(key) == nil)
        for _ in 0..<3 { #expect(library.loader.image(for: key) == nil) }
        #expect(library.started == 1)

        // The picture has come down, and the library says it changed.
        library.isEmpty = false
        library.generation.value += 1
        #expect(try await library.load(key) != nil)
        #expect(library.loader.image(for: key) != nil)
        #expect(library.started == 2)
    }

    @Test("a change that lands while a photo is being asked for is not taken for one it saw")
    func changeDuringTheLoad() async throws {
        let library = StubLibrary()
        library.isEmpty = true
        let key = Self.key(side: 128)
        #expect(library.loader.image(for: key) == nil)
        library.generation.value += 1
        try await settleUntil(within: .seconds(60)) { library.stored.count == 1 }

        library.isEmpty = false
        #expect(try await library.load(key) != nil)
    }

    // MARK: - In a pane

    @Test("a pane on the library asks for its photos' pictures, and for none with previews off")
    func paneAsks() {
        let folder = VFSPath(backend: .photos, path: "/2023/2023-04")
        let (pane, _) = hostedPane(showing: [Self.row], at: folder)
        pane.loadViewIfNeeded()
        let request = pane.rowIconRequest(for: Self.row)
        // A pane reads the setting its app was left with, so say what it is and test that.
        if AppPreferences.shared.showIconPreviews {
            #expect(request.key?.kind == .photo)
            #expect(request.key?.path == "/2023/2023-04/IMG_0089.HEIC")
        } else {
            #expect(request.key == nil)
        }
        #expect(request.placeholder.isEqual(FileIconProvider.placeholder(for: .type(.heic))))
        let month = Handoff.entry(folder, kind: .directory)
        #expect(pane.rowIconRequest(for: month).key == nil)
    }

    /// Drives the app's own loader. It has nothing to give for this path, with or without a grant to the
    /// library, which is what a photo that is still syncing looks like.
    @Test("a pane the library woke asks again for a photo that had no picture")
    func paneAsksAgain() async throws {
        try #require(AppPreferences.shared.showIconPreviews)
        let folder = VFSPath(backend: .photos, path: "/2023/\(UUID().uuidString)")
        let photo = Handoff.entry(folder.appending("IMG_0001.HEIC"))
        let source = windowedPane(
            at: folder,
            backend: Handoff.StubBackend(listings: [folder: [photo]])
        )
        var stored = 0
        RowIconLoader.shared.didStore = { key, _ in if key.path == photo.path.path { stored += 1 } }
        defer { RowIconLoader.shared.didStore = nil }
        try await settleUntil(within: .seconds(60)) {
            source.window.layoutIfNeeded()
            source.window.displayIfNeeded()
            return stored >= 1
        }
        let before = stored
        source.pane.refreshVisibleRowIcons()
        try await Task.sleep(for: .milliseconds(200))
        #expect(stored == before)

        PhotosLibraryChangeMonitor.shared.noteLibraryChanged()
        _ = await source.pane.refreshUnasked(folder, wake: .libraryChange, libraryGeneration: 1)
        try await settleUntil(within: .seconds(60)) { stored > before }
    }

    // MARK: - Helpers

    private static func key(
        side: CGFloat,
        appearance: NSAppearance.Name = .darkAqua
    ) -> RowIconLoader.Key {
        RowIconLoader.Key(
            path: row.path.path,
            modified: row.modificationDate,
            size: row.byteSize,
            kind: .photo,
            pointSize: side,
            scale: 2,
            appearance: appearance.rawValue
        )
    }

    /// How light the picture's corner is, 255 being the stub's own white.
    private static func corner(of image: NSImage) throws -> UInt8 {
        let picture = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let corner = try #require(picture.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)))
        var level: UInt8 = 0
        let context = CGContext(
            data: &level, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0
        )
        context?.draw(corner, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return level
    }
}

/// A loader over a library of white upright pictures, which says what it was asked for.
@MainActor
private final class StubLibrary {
    struct Question: Equatable {
        let path: VFSPath
        let pixels: Int
    }

    let generation = Shared(0)
    private(set) var stored: [NSImage?] = []
    /// How many loads have begun, counted as each is asked for and not once it has run.
    private(set) var started = 0
    private let questions = Shared<[Question]>([])
    private let givesNothing = Shared(false)
    private let floor = Shared(0)
    private(set) lazy var loader: RowIconLoader = {
        let (questions, givesNothing, floor, generation) = (
            questions,
            givesNothing,
            floor,
            generation
        )
        let loader = RowIconLoader(
            photoPicture: { path, pixels in
                questions.value.append(Question(path: path, pixels: pixels))
                return givesNothing.value ? nil : Self.white(height: max(pixels, floor.value))
            },
            libraryGeneration: { generation.value }
        )
        loader.didStartLoad = { [weak self] _ in self?.started += 1 }
        loader.didStore = { [weak self] _, image in self?.stored.append(image) }
        return loader
    }()

    var asked: [Question] { questions.value }

    var isEmpty: Bool {
        get { givesNothing.value }
        set { givesNothing.value = newValue }
    }

    /// The fewest pixels a picture comes with.
    var smallest: Int {
        get { floor.value }
        set { floor.value = newValue }
    }

    /// What a load of `key` gives, once it has.
    func load(_ key: RowIconLoader.Key) async throws -> NSImage? {
        let before = stored.count
        #expect(loader.image(for: key) == nil)
        try await settleUntil(within: .seconds(60)) { stored.count > before }
        return stored[before]
    }

    /// Three quarters as wide as it is high, as a phone's photo is.
    private nonisolated static func white(height: Int) -> CGImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: height * 3 / 4, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: height, height: height))
        return context.makeImage()
    }
}

/// A value the loader's background thread and the test both read.
private final class Shared<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
