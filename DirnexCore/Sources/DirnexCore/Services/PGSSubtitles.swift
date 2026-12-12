import Foundation

/// The display sets of one PGS track as far as they have been read, in the file's order (PLAN.md §M45 ▸
/// Slice 8, docs/PGS-SUBTITLES.md): pictures, where a text track has lines (`SubtitleCueList`).
///
/// A set shows until the next one, so what is on screen is the last set whose time has come. It is the
/// last in the file's order rather than by time: sets that overlap are stored with times that step back,
/// and a film on this Mac holds a clear stamped 20 minutes late, which an order by time would let hold back
/// every line until then.
///
/// Sets are kept as they were stored, a few kilobytes each, and only the one asked for is drawn, since a
/// drawn one can take megabytes. Those the clock has passed are dropped (`forget(before:)`), and a seek
/// starts over (`removeAll()`): what plays next is read again after one.
public struct PGSSubtitles: Sendable {
    /// One display set: its composition, whose block gives it its time, and the palettes and objects it
    /// sends.
    private struct DisplaySet: Sendable {
        let time: Int64
        let composition: PGSComposition
        var content: [PGSSegment] = []
        /// Whether its end has been read, before which it does not show.
        var isWhole = false
    }

    private var sets: [DisplaySet] = []
    /// The segments read before the first composition: the rest of a set that began in a cluster not read.
    private var leading: [PGSSegment] = []

    public init() {}

    /// How many sets are held.
    public var count: Int { sets.count }

    // MARK: - Filling it

    /// Take the next block of the track, which holds a whole set or one segment of it.
    public mutating func append(_ packet: MediaPacket) {
        for segment in PGSSegment.segments(of: packet.data) {
            append(segment, at: packet.time)
        }
    }

    /// Put the blocks of a cluster before everything here: what a look back from a seek brings
    /// (`MediaDemuxing.readEarlier(track:)`). A set the cluster ended in the middle of is made whole.
    public mutating func prepend(_ packets: [MediaPacket]) {
        var earlier = PGSSubtitles()
        for packet in packets {
            earlier.append(packet)
        }
        for segment in leading {
            earlier.append(segment, at: 0)
        }
        earlier.sets += sets
        self = earlier
    }

    /// `time` is the block's, which counts for a composition alone.
    private mutating func append(_ segment: PGSSegment, at time: Int64) {
        if segment.kind == .composition {
            guard let composition = PGSComposition(segment.body) else { return }
            sets.append(DisplaySet(time: time, composition: composition))
        } else if sets.isEmpty {
            leading.append(segment)
        } else if sets[sets.count - 1].isWhole {
            // The rest of a set whose composition is lost, as a damaged rip holds one.
            return
        } else if segment.kind == .end {
            sets[sets.count - 1].isWhole = true
        } else if segment.kind != .window {
            sets[sets.count - 1].content.append(segment)
        }
    }

    /// Drop every set.
    public mutating func removeAll() {
        self = PGSSubtitles()
    }

    /// Drop the sets that no longer matter once the clock is at `time`: those before the epoch of the one
    /// showing then.
    public mutating func forget(before time: Int64) {
        guard let showing = index(showingAt: time), let start = epochStart(of: showing) else { return }
        sets.removeFirst(start)
        leading = []
    }

    // MARK: - What shows

    /// The last whole set, in the file's order, whose time has come at `time`.
    private func index(showingAt time: Int64) -> Int? {
        sets.lastIndex { $0.isWhole && $0.time <= time }
    }

    /// The set its epoch starts with, which drops what came before: itself, or the nearest before it.
    private func epochStart(of index: Int) -> Int? {
        sets[...index].lastIndex { $0.composition.startsAfresh }
    }

    /// Whether what shows at `time` is known from what has been read: a set whose time has come is here, and
    /// it clears the screen or its epoch is here from the start. When not, the line on screen began before
    /// where reading did.
    public func isKnown(at time: Int64) -> Bool {
        guard let showing = index(showingAt: time) else { return false }
        return sets[showing].composition.placements.isEmpty || epochStart(of: showing) != nil
    }

    /// The set showing at `time`: what tells it from the others, or `nil` for an empty screen.
    public func showing(at time: Int64) -> PGSShownSet? {
        guard let index = index(showingAt: time), !sets[index].composition.placements.isEmpty else { return nil }
        return PGSShownSet(time: sets[index].time, number: sets[index].composition.number)
    }

    /// The set showing at `time`, drawn, as a cue with no end of its own; `nil` for an empty screen, or a
    /// set whose palette and objects are not here.
    public func cue(at time: Int64) -> SubtitleCue? {
        guard let index = index(showingAt: time), !sets[index].composition.placements.isEmpty else { return nil }
        var decoder = PGSDecoder()
        for set in sets[(epochStart(of: index) ?? 0)...index] {
            if set.composition.startsAfresh { decoder.startAfresh() }
            for segment in set.content {
                decoder.take(segment)
            }
        }
        return decoder.picture(sets[index].composition).map {
            SubtitleCue(start: sets[index].time, picture: $0)
        }
    }
}

/// Which set of a PGS track shows, by its time and its number, since sets that overlap can share a time.
public struct PGSShownSet: Hashable, Sendable {
    public let time: Int64
    public let number: Int
}
