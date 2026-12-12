import Foundation

/// What a player asks of a container's reader (PLAN.md §M42 ▸ Slices 4 and 5): each track's packets in
/// its own order, and a seek. Matroska's and AVI's demuxers both answer it, so one player plays both.
public protocol MediaDemuxing: Sendable {
    /// The next packet of `track`, or `nil` once the file has no more of it.
    mutating func next(track: UInt64) throws -> MediaPacket?

    /// Start again at `nanoseconds`: pictures at the key frame of `keyTrack` before it, those before
    /// the target coming back as preroll, and sound that ends before it not at all.
    mutating func seek(to nanoseconds: Int64, keyTrack: UInt64?) throws

    /// The packets of `track` read so far with the others' and not yet handed out, taken, without
    /// reading any more of the file: a subtitle's, which come in the clusters the picture and the sound
    /// are read from, and which a player pulling them with `next(track:)` would read the whole film
    /// ahead for (PLAN.md §M45 ▸ Slice 4). Empty for a container that carries no subtitles here.
    mutating func takeRead(track: UInt64) -> [MediaPacket]

    /// The packets of `track` in the nearest cluster that holds any before where the last seek started
    /// reading, and at each next call in the one before that, or `nil` once there is none: a PGS line
    /// still on screen at a seek's target can have begun there, and no index says where (PLAN.md §M45 ▸
    /// Slice 8). Nothing else here moves by it. `nil` at once for a container that carries no PGS.
    mutating func readEarlier(track: UInt64) -> [MediaPacket]?
}

extension MediaDemuxing {
    public mutating func readEarlier(track _: UInt64) -> [MediaPacket]? { nil }
}

extension AVIDemuxer: MediaDemuxing {
    /// Each AVI stream finds its own key frame in its own index, so `keyTrack` is not needed.
    public mutating func seek(to nanoseconds: Int64, keyTrack _: UInt64?) throws {
        seek(to: nanoseconds)
    }

    /// AVI's subtitles are not read.
    public mutating func takeRead(track _: UInt64) -> [MediaPacket] { [] }
}

extension MatroskaDemuxer: MediaDemuxing {}
