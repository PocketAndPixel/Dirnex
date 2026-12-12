import Foundation

/// One frame of a track as a decoder takes it (PLAN.md §M42 ▸ Slice 4): its bytes, when it plays and
/// for how long.
public struct MediaPacket: Equatable, Sendable {
    public let track: UInt64
    /// When it plays, in nanoseconds of the file's clock.
    public let time: Int64
    /// How long it plays, in nanoseconds, when the file or the codec says.
    public let duration: Int64?
    public let data: Data
    public let isKeyframe: Bool
    /// Frames of sound in it, for the codecs whose packets differ (`MediaFrameCounter`).
    public let frameCount: Int?
    /// A picture before a seek's target: decoded, since the pictures after it are made from it, and
    /// not shown.
    public let isPreroll: Bool

    public init(
        track: UInt64,
        time: Int64,
        duration: Int64?,
        data: Data,
        isKeyframe: Bool,
        frameCount: Int?,
        isPreroll: Bool
    ) {
        self.track = track
        self.time = time
        self.duration = duration
        self.data = data
        self.isKeyframe = isKeyframe
        self.frameCount = frameCount
        self.isPreroll = isPreroll
    }
}

/// Hands out the packets of the tracks being played, each track in its own order, reading the file a
/// cluster at a time (PLAN.md §M42 ▸ Slice 4), each cluster in one go (`MatroskaFile.loadCluster(from:)`),
/// and the next one ahead on a queue of its own when asked to (`MatroskaClusterReadAhead`).
///
/// A Matroska file interleaves its tracks in clusters, while a player feeds its picture and its sound
/// to two renderers that each ask when they have room. So a cluster read for one track leaves the other
/// tracks' blocks waiting here until theirs asks. Muxers interleave within a second or two (mkvmerge's
/// clusters in the film run five seconds at most), which is how much waits.
public struct MatroskaDemuxer: Sendable {
    public let file: MatroskaFile
    /// Reads the next cluster while this one is handed out, or `nil` to read each when it is needed.
    private let readAhead: MatroskaClusterReadAhead?
    private var states: [UInt64: TrackState]
    private var nextCluster: UInt64?
    /// Where the last seek wants playback to start, in nanoseconds. Packets before it are preroll or
    /// passed over; the ones after it never meet it again.
    private var target: Int64?
    /// The cues, read on the first seek: the film's lie 10 GB along and cost a millisecond, which a
    /// cursor passing over the file should not pay.
    private var cues: [MatroskaCuePoint]?
    /// For each track looked back for since the last seek, the cluster to look before next: where the seek
    /// started reading, then each cluster read (`readEarlier(track:)`).
    private var lookedBackTo: [UInt64: UInt64] = [:]
    /// Where the last seek started reading, or `nil` before one, when nothing lies before.
    private var readingStart: UInt64?

    /// How each track is timed and counted.
    private struct TrackState: Sendable {
        let track: MatroskaTrack
        let counter: MediaFrameCounter?
        /// How long one packet lasts when they all last the same: the track's default duration, or
        /// the codec's frames per packet.
        let step: Int64?
        let sampleRate: Double?
        var queue: [MediaPacket] = []
        var head = 0
        var previousBlock: Int?
        /// Set by a seek on a picture track: frames before the next key frame depend on frames the
        /// decoder never saw, so they are passed over.
        var awaitsKeyframe = false
        /// Whether its blocks say how long they last. PGS's do not: one shows until the next, and the
        /// muxer writes none or zero, so none is ever over by a seek's target (docs/PGS-SUBTITLES.md ▸
        /// In Matroska).
        let saysDuration: Bool
    }

    /// A demuxer for `tracks` of `file`, at the first cluster, which reads each next cluster ahead
    /// when `readingAhead` says so: a player does, so that the network is not in its way.
    public init(file: MatroskaFile, tracks: [MatroskaTrack], readingAhead: Bool = false) {
        self.file = file
        readAhead = readingAhead ? MatroskaClusterReadAhead(file: file) : nil
        nextCluster = file.firstClusterOffset
        var states: [UInt64: TrackState] = [:]
        for track in tracks {
            let audio = track.kind == .audio ? track.sampleFormat().flatMap { format -> MediaSampleFormat.Audio? in
                if case let .audio(audio) = format { return audio }
                return nil
            } : nil
            // A subtitle lasts what its block says, which a track's default duration does not
            // override (Matroska's specification, `BlockDuration`).
            let step = track.kind == .subtitle ? nil : track.defaultDuration
            states[track.number] = TrackState(
                track: track,
                counter: MediaFrameCounter(track),
                step: step.map { Int64(clamping: $0) } ?? audio?.packetDuration,
                sampleRate: audio?.sampleRate,
                saysDuration: !track.isPictureSubtitle
            )
        }
        self.states = states
    }

    /// The next packet of `track`, or `nil` once the file has no more of it.
    public mutating func next(track: UInt64) throws -> MediaPacket? {
        guard states[track] != nil else { return nil }
        while states[track]!.head == states[track]!.queue.count {
            guard let offset = nextCluster, let loaded = try loadCluster(from: offset) else {
                nextCluster = nil
                return nil
            }
            nextCluster = loaded.cluster.nextOffset
            try take(loaded)
        }
        let packet = states[track]!.queue[states[track]!.head]
        states[track]!.head += 1
        if states[track]!.head > 256 {
            states[track]!.queue.removeFirst(states[track]!.head)
            states[track]!.head = 0
        }
        return packet
    }

    /// The packets of `track` waiting here from the clusters read so far, taken; nothing more is read
    /// (`MediaDemuxing.takeRead(track:)`).
    public mutating func takeRead(track: UInt64) -> [MediaPacket] {
        guard let state = states[track], state.head < state.queue.count else { return [] }
        let taken = Array(state.queue[state.head...])
        states[track]!.queue = []
        states[track]!.head = 0
        return taken
    }

    /// Start again at `nanoseconds`, reading the file's cues the first time (`seek(to:cues:keyTrack:)`).
    /// A file whose cues cannot be read is sought by walking its clusters.
    public mutating func seek(to nanoseconds: Int64, keyTrack: UInt64?) throws {
        if cues == nil { cues = (try? file.cues()) ?? [] }
        try seek(to: nanoseconds, cues: cues ?? [], keyTrack: keyTrack)
    }

    /// Start again at the cluster to read for `nanoseconds`: the one the last cue at or before it names
    /// for `keyTrack` (the picture, whose key frames the cues mark), or, with no cues, the last cluster
    /// at or before it holding one of `keyTrack`'s key frames. Pictures before the target come back as
    /// preroll, and sound that ends before it does not come back at all.
    ///
    /// A subtitle line still showing at the target whose block lies before that cluster is read from
    /// where the cues say it is, and waits first in its track (`queueLinesShowing`).
    public mutating func seek(to nanoseconds: Int64, cues: [MatroskaCuePoint], keyTrack: UInt64?) throws {
        self.cues = cues
        let target = max(0, nanoseconds)
        let scale = Int64(clamping: max(1, file.info.timestampScale))
        let ticks = target / scale
        if !cues.isEmpty, let track = keyTrack ?? states.keys.min() {
            nextCluster = MatroskaFile.cue(atOrBefore: ticks, track: track, in: cues)?.position.clusterOffset
                ?? file.firstClusterOffset
        } else {
            nextCluster = try clusterByWalking(to: target, keyTrack: keyTrack)
        }
        self.target = target
        for number in states.keys {
            states[number]!.queue = []
            states[number]!.head = 0
            states[number]!.previousBlock = nil
            states[number]!.awaitsKeyframe = states[number]!.track.kind == .video
        }
        readingStart = nextCluster
        lookedBackTo = [:]
        if !cues.isEmpty, let start = nextCluster {
            queueLinesShowing(at: ticks, before: start, cues: cues)
        }
    }

    /// The blocks of a PGS track in the nearest cluster before where the last seek started reading, then at
    /// each next call in the one before (`MediaDemuxing.readEarlier(track:)`), read whole, as a player
    /// reads every cluster.
    ///
    /// The index says which clusters hold the track, and no more than that can be taken from it: mkvmerge
    /// 6.8 gives every block of one time the place of the last of them (docs/PGS-SUBTITLES.md ▸ In
    /// Matroska). So nothing comes for a file whose index leaves the track out.
    public mutating func readEarlier(track: UInt64) -> [MediaPacket]? {
        guard var state = states[track], let bound = lookedBackTo[track] ?? readingStart,
              let offset = (cues ?? []).lazy.flatMap(\.positions)
                  .filter({ $0.track == track && $0.clusterOffset < bound })
                  .map(\.clusterOffset).max(),
              let loaded = try? file.loadCluster(from: offset)
        else { return nil }
        lookedBackTo[track] = offset
        return loaded.cluster.blocks.filter { $0.track == track }.flatMap { block in
            block.frames.indices.compactMap { index in
                try? packet(index, of: block, state: &state) {
                    try file.frame(index, of: block, in: loaded)
                }
            }
        }
    }

    /// The last cluster at or before `target` that starts a picture, found by reading every cluster's
    /// blocks from the first, which is what a file with no cues leaves (a live recording's).
    private func clusterByWalking(to target: Int64, keyTrack: UInt64?) throws -> UInt64? {
        var best = file.firstClusterOffset
        var offset = file.firstClusterOffset
        while let at = offset, let cluster = try file.cluster(from: at) {
            guard file.nanoseconds(ticks: Int64(clamping: cluster.timestamp)) <= target else { break }
            if keyTrack == nil || cluster.blocks.contains(
                where: { $0.track == keyTrack && $0.isKeyframe }
            ) {
                best = cluster.offset
            }
            offset = cluster.nextOffset
        }
        return best
    }

    private func loadCluster(from offset: UInt64) throws -> MatroskaLoadedCluster? {
        if let readAhead { return try readAhead.cluster(from: offset) }
        return try file.loadCluster(from: offset)
    }

    /// Queue the frames of `loaded` that belong to the tracks being played.
    private mutating func take(_ loaded: MatroskaLoadedCluster) throws {
        for block in loaded.cluster.blocks {
            guard var state = states[block.track] else { continue }
            if state.awaitsKeyframe {
                guard block.isKeyframe else { continue }
                state.awaitsKeyframe = false
            }
            for index in block.frames.indices {
                do {
                    guard let packet = try packet(index, of: block, state: &state, data: {
                        try file.frame(index, of: block, in: loaded)
                    }) else { continue }
                    state.queue.append(packet)
                } catch MatroskaError.unreadableFrames {
                    // A compressed frame that is damaged: the track goes on without it, where an error
                    // from here would end the film.
                    continue
                }
            }
            states[block.track] = state
        }
    }

    /// Frame `index` of `block` as a packet, its bytes from `data`, which is not asked for a frame
    /// whose time is unknown; `nil` for that frame, and for sound or a subtitle that ends before the
    /// target.
    private func packet(
        _ index: Int,
        of block: MatroskaBlock,
        state: inout TrackState,
        data: () throws -> Data
    ) throws -> MediaPacket? {
        let start = file.nanoseconds(ticks: block.timestamp)
        let time: Int64
        if let stated = file.frameTime(index, of: block) {
            time = stated
        } else if let step = state.step {
            time = start &+ step &* Int64(index)
        } else {
            return nil
        }
        let data = try data()
        var frameCount: Int?
        if let counter = state.counter, let counted = counter.frames(
            in: data,
            previousBlock: state.previousBlock
        ) {
            frameCount = counted.frames
            state.previousBlock = counted.block
        }
        let duration = frameCount.flatMap { frames in
            state.sampleRate.map { Int64((Double(frames) * 1_000_000_000 / $0).rounded()) }
        } ?? state.step ?? (state.saysDuration ? block.duration : nil).map {
            file.nanoseconds(ticks: Int64(clamping: $0))
        }
        var isPreroll = false
        if let target, time < target {
            if state.track.kind == .video {
                isPreroll = true
            } else if state.saysDuration, time &+ (duration ?? 0) <= target {
                return nil
            }
        }
        return MediaPacket(
            track: block.track,
            time: time,
            duration: duration,
            data: data,
            isKeyframe: block.isKeyframe,
            frameCount: frameCount,
            isPreroll: isPreroll
        )
    }
}

extension MatroskaDemuxer {
    /// Queue the lines of each subtitle track showing at `ticks` whose blocks lie before `start`, where
    /// reading starts, so that reading never meets them (PLAN.md §M45 ▸ Slice 5). They are read in the
    /// file's order, which keeps the lines of several tracks in one window (`MatroskaIndexedBlockReader`).
    /// A line that cannot be read is left out, and the picture and the sound go on as they did before.
    private mutating func queueLinesShowing(
        at ticks: Int64,
        before start: UInt64,
        cues: [MatroskaCuePoint]
    ) {
        var wanted: [(track: UInt64, position: MatroskaCuePoint.Position)] = []
        for number in states.keys
            where states[number]!.track.kind == .subtitle && states[number]!.saysDuration {
            for (_, position) in MatroskaFile.positions(showingAt: ticks, track: number, in: cues)
                where position.clusterOffset < start {
                wanted.append((number, position))
            }
        }
        wanted.sort {
            ($0.position.clusterOffset, $0.position.relativePosition ?? 0)
                < ($1.position.clusterOffset, $1.position.relativePosition ?? 0)
        }
        var reader = MatroskaIndexedBlockReader(file: file)
        for (number, position) in wanted {
            guard let (block, frames) = try? reader.block(at: position) else { continue }
            var state = states[number]!
            for (index, data) in frames.enumerated() {
                if let packet = try? packet(index, of: block, state: &state, data: { data }) {
                    state.queue.append(packet)
                }
            }
            states[number] = state
        }
    }
}

extension MatroskaFile {
    /// The first key frame of `track`, from the first `clusters` clusters, which is where every file
    /// seen starts its picture: VP9's configuration is read from it (`VP9FrameHeader`).
    public func firstKeyframe(track: UInt64, searching clusters: Int = 8) throws -> Data? {
        var offset = firstClusterOffset
        for _ in 0..<clusters {
            guard let at = offset, let cluster = try cluster(from: at) else { return nil }
            if let block = cluster.blocks.first(where: { $0.track == track && $0.isKeyframe }),
               !block.frames.isEmpty {
                return try frame(0, of: block)
            }
            offset = cluster.nextOffset
        }
        return nil
    }

    /// The first key frame of each of `tracks`, read in one pass over the first `clusters` clusters:
    /// DTS's layout is read from its first frame, and a film can carry four DTS tracks.
    public func firstKeyframes(tracks: Set<UInt64>, searching clusters: Int = 8) throws -> [
        UInt64: Data
    ] {
        var found: [UInt64: Data] = [:]
        var offset = firstClusterOffset
        for _ in 0..<clusters where found.count < tracks.count {
            guard let at = offset, let cluster = try cluster(from: at) else { break }
            for block in cluster.blocks where tracks.contains(block.track) && found[block.track] == nil
                && block.isKeyframe && !block.frames.isEmpty {
                found[block.track] = try frame(0, of: block)
            }
            offset = cluster.nextOffset
        }
        return found
    }
}
