import DirnexCore
import Foundation

/// The PGS tracks of a film the core's player plays (PLAN.md §M45 ▸ Slice 8): their display sets, taken
/// from the demuxer on the feed's queue, and the one showing, drawn for the main actor.
///
/// A set does not say how long it shows: the next one ends it. So what is on screen rests on every set
/// between where reading started and the clock, which text lines, each with its end, do not need. Three
/// things follow. A seek drops the sets read before it. Nothing is answered for a time reading has not
/// come to yet. And when a line on screen at a seek's target began before where reading started, the
/// clusters before are read for it, for the track showing alone.
///
/// `@unchecked Sendable` for what `lock` guards, and for `showing` and `lookedBack`, which the feed's queue
/// alone touches.
final class SampleBufferPictureSubtitles: @unchecked Sendable {
    /// The PGS tracks the demuxer reads, by number.
    let tracks: [UInt64]
    private let lock = NSLock()
    private var sets: [UInt64: PGSSubtitles] = [:]
    /// How far the film has been read since the last seek, every set up to there being in `sets`, or `nil`
    /// before anything has.
    private var readTo: Int64?
    /// The set last asked for, drawn, so that twenty checks a second draw it once, and what `sets` had been
    /// through by then: more put before them can complete what a set shows.
    private var drawn: Drawn?
    private var revision = 0
    /// The PGS track showing, or `nil` for none or one of text.
    private var showing: UInt64?
    /// The tracks looked back for since the last seek.
    private var lookedBack: Set<UInt64> = []

    private struct Drawn {
        let track: UInt64
        let set: PGSShownSet
        let revision: Int
        let cue: SubtitleCue?
    }

    /// The most clusters looked through for a line that began before reading did. Over 12 713 seeks in 60
    /// films none needed more than two (docs/PGS-SUBTITLES.md ▸ In Matroska).
    static let lookBackLimit = 4

    init(tracks: [UInt64]) {
        self.tracks = tracks
    }

    // MARK: - On the feed's queue

    /// Drop everything read: reading starts again somewhere else.
    func restart() {
        guard !tracks.isEmpty else { return }
        lookedBack = []
        lock.withLock {
            sets = [:]
            readTo = nil
            revision += 1
        }
    }

    /// Show `track`, or none of these, looking back for the line on screen at `time`.
    func show(_ track: UInt64?, at time: Int64, from demuxer: inout any MediaDemuxing) {
        showing = track.flatMap { tracks.contains($0) ? $0 : nil }
        lookBack(at: time, from: &demuxer)
    }

    /// Take the sets `demuxer` has read, with the film read up to `end`, and drop those the clock, at
    /// `time`, has passed.
    func collect(from demuxer: inout any MediaDemuxing, readTo end: Int64?, at time: Int64) {
        guard !tracks.isEmpty else { return }
        for track in tracks {
            let packets = demuxer.takeRead(track: track)
            lock.withLock {
                for packet in packets { sets[track, default: PGSSubtitles()].append(packet) }
                sets[track]?.forget(before: time)
            }
        }
        guard let end else { return }
        // Before the answers start, so that a line found by looking back is there from the first.
        if end >= time { lookBack(at: time, from: &demuxer) }
        lock.withLock { readTo = end }
    }

    /// Read the clusters before where reading started until what the track showing has on screen at `time`
    /// is known, once after each seek.
    private func lookBack(at time: Int64, from demuxer: inout any MediaDemuxing) {
        guard let showing, lookedBack.insert(showing).inserted else { return }
        for _ in 0..<Self.lookBackLimit {
            let isKnown = lock.withLock { sets[showing]?.isKnown(at: time) ?? false }
            guard !isKnown, let earlier = demuxer.readEarlier(track: showing) else { return }
            lock.withLock {
                sets[showing, default: PGSSubtitles()].prepend(earlier)
                revision += 1
            }
        }
    }

    // MARK: - On the main actor

    /// What `track` shows at `time`, or none, or `nil` while reading has not come to `time`, when it is not
    /// known.
    func cues(track: UInt64, at time: Int64) -> [SubtitleCue]? {
        // Drawn outside the lock, which the feed's queue takes as it reads.
        let (list, last, revision) = lock.withLock {
            ((readTo ?? .min) >= time ? sets[track] ?? PGSSubtitles() : nil, drawn, revision)
        }
        guard let list else { return nil }
        guard let set = list.showing(at: time) else { return [] }
        if let last, last.track == track, last.set == set, last.revision == revision {
            return last.cue.map { [$0] } ?? []
        }
        let cue = list.cue(at: time)
        lock.withLock { drawn = Drawn(track: track, set: set, revision: revision, cue: cue) }
        return cue.map { [$0] } ?? []
    }

    /// How many sets of `track` are held. For the tests.
    func count(track: UInt64) -> Int {
        lock.withLock { sets[track]?.count ?? 0 }
    }
}
