import DirnexCore
import Foundation

/// The subtitle cues the core's player has read (PLAN.md §M45 ▸ Slice 4): taken from the demuxer on the
/// feed's queue, as they come in the clusters the picture and the sound are read from, and asked for on
/// the main actor as the clock moves.
///
/// Every text track's cues are kept, not only the one showing: they are a few kilobytes a film, and a
/// track picked mid-film then shows the cue on screen at once rather than from the next one read.
/// `@unchecked Sendable` for `lists`, which `lock` guards.
final class SampleBufferSubtitles: @unchecked Sendable {
    /// The text tracks the demuxer reads, by number, with their formats.
    let formats: [UInt64: SubtitleFormat]
    private let lock = NSLock()
    private var lists: [UInt64: SubtitleCueList] = [:]

    init(formats: [UInt64: SubtitleFormat]) {
        self.formats = formats
    }

    /// Take what `demuxer` has read of each track, reading nothing more. On the feed's queue.
    func collect(from demuxer: inout any MediaDemuxing) {
        for (number, format) in formats {
            let cues = demuxer.takeRead(track: number).compactMap { SubtitleCue($0, format: format) }
            guard !cues.isEmpty else { continue }
            lock.withLock {
                for cue in cues {
                    lists[number, default: SubtitleCueList()].insert(cue)
                }
            }
        }
    }

    /// The cues of `track` showing at `seconds`, in the order they start.
    func showing(track: UInt64, at seconds: Double) -> [SubtitleCue] {
        guard seconds.isFinite else { return [] }
        let time = Int64((seconds * 1_000_000_000).rounded())
        return lock.withLock { lists[track]?.showing(at: time) ?? [] }
    }

    /// How many cues of `track` have been read. For the tests.
    func count(track: UInt64) -> Int {
        lock.withLock { lists[track]?.cues.count ?? 0 }
    }
}
