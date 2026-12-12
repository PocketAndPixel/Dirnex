import DirnexCore
import Foundation

/// The subtitle cues the core's player has read (PLAN.md §M45 ▸ Slice 4): taken from the demuxer on the
/// feed's queue, as they come in the clusters the picture and the sound are read from, and asked for on
/// the main actor as the clock moves.
///
/// Every text track's cues are kept, not only the one showing: they are a few kilobytes a film, and a
/// track picked mid-film then shows the cue on screen at once rather than from the next one read. PGS
/// tracks go by rules of their own (`pictures`, §M45 ▸ Slice 8).
/// `@unchecked Sendable` for `lists`, which `lock` guards.
final class SampleBufferSubtitles: @unchecked Sendable {
    /// The subtitle tracks the demuxer reads, by number, with their formats.
    let formats: [UInt64: SubtitleFormat]
    /// The PGS ones among them.
    let pictures: SampleBufferPictureSubtitles
    private let lock = NSLock()
    private var lists: [UInt64: SubtitleCueList] = [:]

    init(formats: [UInt64: SubtitleFormat]) {
        self.formats = formats
        pictures = SampleBufferPictureSubtitles(
            tracks: formats.filter { $0.value == .pgs }.map(\.key).sorted()
        )
    }

    /// Take what `demuxer` has read of each track, reading nothing more but what a PGS track needs after a
    /// seek, with the film read up to `end` and the clock at `time`. On the feed's queue.
    func collect(from demuxer: inout any MediaDemuxing, readTo end: Int64?, at time: Int64) {
        pictures.collect(from: &demuxer, readTo: end, at: time)
        for (number, format) in formats where format != .pgs {
            let cues = demuxer.takeRead(track: number).compactMap { SubtitleCue($0, format: format) }
            guard !cues.isEmpty else { continue }
            lock.withLock {
                for cue in cues {
                    lists[number, default: SubtitleCueList()].insert(cue)
                }
            }
        }
    }

    /// The cues of `track` showing at `seconds`, in the order they start, or `nil` while that is not known
    /// yet: a PGS track's, until reading has come to where a seek went.
    func showing(track: UInt64, at seconds: Double) -> [SubtitleCue]? {
        guard seconds.isFinite else { return [] }
        let time = Int64((seconds * 1_000_000_000).rounded())
        if formats[track] == .pgs { return pictures.cues(track: track, at: time) }
        return lock.withLock { lists[track]?.showing(at: time) ?? [] }
    }

    /// How many cues of `track`, one of text, have been read. For the tests.
    func count(track: UInt64) -> Int {
        lock.withLock { lists[track]?.cues.count ?? 0 }
    }
}
