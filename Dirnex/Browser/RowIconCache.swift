import AppKit

/// The images `RowIconLoader` keeps, held to a number of bytes (PLAN.md §M47 Slice 3).
///
/// It used to count images, 4 000 of them. That is 16 MB at a row's size, and at the grid's largest
/// tile it would have been several gigabytes: a photograph at 256 points is 0.7 MB on a Retina screen.
///
/// An `NSCache`, for letting go under memory pressure by itself. Its documentation calls a cost limit
/// "not strict". Measured 2026-12-22 on macOS 27.2 it was: over 4 000 pictures it never held more than
/// the limit, it dropped the least recently used first, and it kept no entry larger than the limit.
/// Once macOS has warned that memory is low, it keeps nothing it is given until macOS says otherwise.
@MainActor
final class RowIconCache {
    /// About 190 photographs at the largest tile and 750 at half that, which is several screenfuls in
    /// each pane, or thirty thousand rows' icons. A picture that was let go of is quick to get back:
    /// Quick Look remembers it for the size it was asked at, and gave one again in about 10 ms.
    static let byteLimit = 128 * 1024 * 1024

    /// What an entry costs beside its pixels: a path, a key and the cache's own node, rounded up. It is
    /// also all that a file with no picture costs, so a folder of a hundred thousand of them is held to
    /// the limit as well.
    static let entryCost = 1024

    private let cache = NSCache<CacheKey, Entry>()

    init(byteLimit: Int = RowIconCache.byteLimit) {
        cache.totalCostLimit = byteLimit
    }

    /// What a load gave for `key`: `.some(nil)` is a file known to have no picture, and `nil` one that
    /// is not in the cache.
    func result(for key: RowIconLoader.Key) -> NSImage?? {
        cache.object(forKey: CacheKey(key)).map(\.image)
    }

    /// Keep `image`, or that there is none, at the cost of the `pixels` it draws.
    func store(_ image: NSImage?, pixels: CGImage?, for key: RowIconLoader.Key) {
        cache.setObject(Entry(image), forKey: CacheKey(key), cost: Self.cost(of: pixels))
    }

    func forget(_ key: RowIconLoader.Key) {
        cache.removeObject(forKey: CacheKey(key))
    }

    static func cost(of pixels: CGImage?) -> Int {
        entryCost + (pixels.map { $0.bytesPerRow * $0.height } ?? 0)
    }
}

/// `NSCache` wants an object for a key.
private final class CacheKey: NSObject {
    let key: RowIconLoader.Key

    init(_ key: RowIconLoader.Key) {
        self.key = key
    }

    override var hash: Int { key.hashValue }

    override func isEqual(_ object: Any?) -> Bool {
        (object as? CacheKey)?.key == key
    }
}

/// What a load gave, `nil` included: a file with no thumbnail is remembered as having none.
private final class Entry {
    let image: NSImage?

    init(_ image: NSImage?) {
        self.image = image
    }
}
