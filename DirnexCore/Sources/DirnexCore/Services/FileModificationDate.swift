import Foundation

/// Gives a file the modification date a Save set beside a write that would move it: a film's rewrite and a
/// batch of photos and songs, each queued after the Save's own attributes (PLAN.md §M46 ▸ Slices 4 and 8).
enum FileModificationDate {
    /// Gives the file at `path` the modification date `date`, leaving its access date alone. Cut to the
    /// microsecond, as `FileAttributeIO`'s `utimes` cuts it, so the date reads back as Get Info set it.
    static func set(_ date: Date, ofFileAt path: String) {
        let interval = date.timeIntervalSince1970
        let seconds = interval.rounded(.down)
        let microseconds = Int((interval - seconds) * 1_000_000)
        var times = [
            timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)),
            timespec(tv_sec: Int(seconds), tv_nsec: microseconds * 1000)
        ]
        _ = utimensat(AT_FDCWD, path, &times, 0)
    }
}
