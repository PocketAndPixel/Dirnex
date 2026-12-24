import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// What a tile draws while its picture loads at a new size: the one it had, at that size (PLAN.md §M47
/// Slice 6). How large that is, is `RowIconTests`.
@MainActor
@Suite("A picture standing in for one still loading")
struct RowIconStandInTests {
    /// Before every test here: what a cache keeps can only be seen while macOS is not short of memory.
    init() {
        MemoryWarning.simulate(.none)
    }

    @Test("a picture loaded at one size is drawn at the next, until that one's own is in")
    func standsIn() async throws {
        let file = try PictureFile()
        defer { file.remove() }
        let loader = RowIconLoader()
        let medium = try await file.load(128, with: loader)
        loader.holdsLoads = true
        for side in [256, 64] as [CGFloat] {
            let standIn = try #require(loader.image(for: file.key(side, loader)))
            #expect(standIn.size == NSSize(width: side, height: side))
            // It is the same picture and not a corner of it: red on the left, blue on the right.
            #expect(Self.drawn(standIn, at: 0.25) == [255, 0, 0])
            #expect(Self.drawn(standIn, at: 0.75) == [0, 0, 255])
        }
        // The one in the cache is drawn at its own size still.
        #expect(medium.size == NSSize(width: 128, height: 128))

        loader.holdsLoads = false
        let large = file.key(256, loader)
        try await settleUntil(within: .seconds(60)) {
            loader.image(for: large)?.representations.first?.pixelsWide == 512
        }
    }

    @Test("of several, the largest stands in")
    func theLargest() async throws {
        let file = try PictureFile()
        defer { file.remove() }
        let loader = RowIconLoader()
        let loaded = [
            try await file.load(64, with: loader), try await file.load(256, with: loader)
        ]
        loader.holdsLoads = true
        let standIn = loader.image(for: file.key(96, loader))
        #expect(standIn?.representations.first?.pixelsWide == 512)
        #expect(loaded.count == 2)
    }

    /// A row's sixteen points would be a smear in a tile, and a list has the one size.
    @Test("a row's picture and a tile's never stand in for each other")
    func rowsAndTiles() async throws {
        let file = try PictureFile()
        defer { file.remove() }
        let loader = RowIconLoader()
        let row = try await file.load(16, with: loader)
        loader.holdsLoads = true
        #expect(loader.image(for: file.key(128, loader)) == nil)
        loader.holdsLoads = false
        let tile = try await file.load(128, with: loader)
        loader.holdsLoads = true
        #expect(loader.image(for: file.key(20, loader)) == nil)
        #expect(row.size.width < tile.size.width)
    }

    @Test("a file changed since gets no picture of what it was")
    func changedFile() async throws {
        let file = try PictureFile()
        defer { file.remove() }
        let loader = RowIconLoader()
        let old = try await file.load(128, with: loader)
        loader.holdsLoads = true
        #expect(loader.image(for: file.key(256, loader, modified: .distantPast)) == nil)
        #expect(loader.image(for: file.key(256, loader)) != nil)
        #expect(old.isValid)
    }

    /// The color `image` draws across its width, drawn through AppKit as a tile does.
    private static func drawn(_ image: NSImage, at share: CGFloat) -> [Int]? {
        let side = Int(image.size.width)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let color = bitmap.colorAt(x: Int(CGFloat(side) * share), y: side / 2) else { return nil }
        // Whole primaries, whatever the color space did to them on the way.
        return [color.redComponent, color.greenComponent, color.blueComponent].map {
            $0 > 0.5 ? 255 : 0
        }
    }
}

/// A square picture on disk, red on its left half and blue on its right, large enough for any tile.
@MainActor
private struct PictureFile {
    private static let modified = Date(timeIntervalSince1970: 1_700_000_000)
    private let folder: URL
    private let url: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("RowIconStandInTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        url = folder.appendingPathComponent("halves.png")
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 300, y: 0, width: 300, height: 600))
        let image = try #require(context.makeImage())
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try #require(png).write(to: url)
    }

    func remove() {
        try? FileManager.default.removeItem(at: folder)
    }

    func key(
        _ side: CGFloat, _ loader: RowIconLoader, modified: Date = PictureFile.modified
    ) -> RowIconLoader.Key {
        loader.key(
            for: FileEntry(
                path: .local(url.path), name: "halves.png", kind: .file, byteSize: 1,
                modificationDate: modified, creationDate: modified, isHidden: false,
                permissions: 0o644, inode: 0
            ),
            kind: .thumbnail, pointSize: side, scale: 2,
            appearance: NSAppearance(named: .darkAqua) ?? NSApp.effectiveAppearance
        )
    }

    /// The picture at `side`, once it is in. Held by the test, as a tile drawing it would.
    func load(_ side: CGFloat, with loader: RowIconLoader) async throws -> NSImage {
        let key = key(side, loader)
        var results: [NSImage?] = []
        loader.didStore = { stored, image in if stored == key { results.append(image) } }
        defer { loader.didStore = nil }
        _ = loader.image(for: key)
        try await settleUntil(within: .seconds(60)) { !results.isEmpty }
        let loaded = try #require(results.first)
        return try #require(loaded)
    }
}
