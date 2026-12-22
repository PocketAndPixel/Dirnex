import Darwin

/// What macOS last told this process about memory, which decides whether an `NSCache` keeps anything.
///
/// Measured 2026-12-22 on macOS 27.2: from a low-memory warning until macOS says that memory is fine
/// again, an `NSCache` keeps nothing it is given. A warning can come once, early in a run, and stand for
/// the rest of it, so a test of what a cache keeps says first that memory is fine.
///
/// The caches are told through `cache_simulate_memory_warning_event`, which libcache exports and no
/// header declares. It speaks to this process alone, where `memory_pressure -S` warns the whole Mac.
enum MemoryWarning: UInt64 {
    /// The values of `DispatchSource.MemoryPressureEvent`.
    case none = 1
    case low = 2

    /// Tell this process's caches, and whether there was a way to.
    @discardableResult
    static func simulate(_ level: MemoryWarning) -> Bool {
        let everyImage = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let symbol = dlsym(everyImage, "cache_simulate_memory_warning_event") else { return false }
        typealias Simulate = @convention(c) (UInt64) -> Void
        unsafeBitCast(symbol, to: Simulate.self)(level.rawValue)
        return true
    }
}
