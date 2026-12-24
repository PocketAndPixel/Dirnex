import AppKit
import Testing

@testable import Dirnex

/// The loader's images are held to a number of bytes, whatever size they are drawn at (PLAN.md §M47
/// Slice 3). Each test has a cache of its own. What is in it is read back by asking for every key,
/// which is how the loader finds out too.
@MainActor
@Suite("Row icon cache")
struct RowIconCacheTests {
    /// Before every test here: what a cache keeps can only be seen while macOS is not short of memory.
    init() {
        MemoryWarning.simulate(.none)
    }

    /// The control for `init`. If this fails, the other tests here fail whenever the Mac is low on memory.
    @Test("a low-memory warning stops the cache keeping anything, and the tests can end it")
    func warningCanBeEnded() throws {
        let kept = {
            let cache = RowIconCache()
            let key = Self.key("/list/a.png", pointSize: 20)
            cache.store(nil, pixels: nil, for: key)
            return cache.result(for: key) != nil
        }
        defer { MemoryWarning.simulate(.none) }
        try #require(MemoryWarning.simulate(.low))
        #expect(!kept())
        MemoryWarning.simulate(.none)
        #expect(kept())
    }

    /// The slice's exit criterion. A photograph at 256 points on a Retina screen, 4 000 times, is 2.7 GB.
    @Test("4 000 pictures at the largest tile stay under the budget, and the last seen are kept")
    func walkStaysUnderBudget() throws {
        let cache = RowIconCache()
        let keys = (0..<4000).map { Self.key("/photos/\($0).jpg", pointSize: 256) }
        // Counted here rather than with the cache's own arithmetic, which is what is being checked.
        let pictureBytes = 512 * 341 * 4
        for key in keys {
            try autoreleasepool {
                let pixels = try Self.pixels(width: 512, height: 341)
                cache.store(NSImage(cgImage: pixels, size: .zero), pixels: pixels, for: key)
            }
        }
        let kept = keys.indices.filter { cache.result(for: keys[$0]) != nil }
        #expect(kept.count * pictureBytes <= RowIconCache.byteLimit)
        // Not by keeping next to nothing: several screenfuls, and the ones just walked past.
        #expect(kept.count > 100)
        #expect(kept == Array(keys.indices.suffix(kept.count)))
    }

    @Test("a picture still being asked for outlives newer ones that are not")
    func recentlyUsedIsKept() throws {
        let cache = RowIconCache(byteLimit: 10 * 1024 * 1024)
        let keys = (0..<100).map { Self.key("/photos/\($0).jpg", pointSize: 256) }
        let pixels = try Self.pixels(width: 512, height: 512)
        for key in keys {
            cache.store(NSImage(cgImage: pixels, size: .zero), pixels: pixels, for: key)
            _ = cache.result(for: keys[0])
        }
        #expect(cache.result(for: keys[0]) != nil)
        #expect(cache.result(for: keys[1]) == nil)
    }

    @Test("a file with no picture is remembered as that, and costs something too")
    func missesAreBounded() {
        let cache = RowIconCache(byteLimit: 100 * RowIconCache.entryCost)
        let keys = (0..<1000).map { Self.key("/code/\($0).bin", pointSize: 128) }
        for key in keys {
            cache.store(nil, pixels: nil, for: key)
        }
        let kept = keys.filter { cache.result(for: $0) != nil }
        #expect(kept.count == 100)
        let last = cache.result(for: keys[999])
        #expect(last == .some(nil))
        cache.forget(keys[999])
        #expect(cache.result(for: keys[999]) == nil)
    }

    /// As many rows' icons as the cache held when it counted them.
    @Test("a row's icons fit by the thousand")
    func rowIconsFit() throws {
        let cache = RowIconCache()
        let pixels = try Self.pixels(width: 40, height: 40)
        let keys = (0..<4000).map { Self.key("/list/\($0).png", pointSize: 20) }
        for key in keys {
            cache.store(NSImage(cgImage: pixels, size: .zero), pixels: pixels, for: key)
        }
        #expect(keys.allSatisfy { cache.result(for: $0) != nil })
    }

    // MARK: - Helpers

    private static func key(_ path: String, pointSize: CGFloat) -> RowIconLoader.Key {
        RowIconLoader.Key(
            path: path,
            modified: Date(timeIntervalSince1970: 0),
            size: 1,
            kind: .thumbnail,
            pointSize: pointSize,
            scale: 2,
            appearance: NSAppearance.Name.aqua.rawValue
        )
    }

    private static func pixels(width: Int, height: Int) throws -> CGImage {
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try #require(context.makeImage())
    }
}
