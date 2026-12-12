import Foundation

/// Hands out the objects of the streams being played, each stream in its own order (PLAN.md §M44 ▸
/// Slice 1, docs/WINDOWS-MEDIA.md ▸ Objects from payloads).
///
/// An ASF file interleaves its streams packet by packet, and a picture runs over many packets: the WMV
/// sample's key pictures over up to 37 of 8000 bytes. So, as Matroska's demuxer does with a cluster,
/// this reads packets about a megabyte at a time, builds each stream's objects from their pieces, and
/// keeps one stream's finished objects waiting until its renderer asks.
///
/// **A sound whose format is given comes out a frame at a time** where its frames carry headers (MP3,
/// MP2, AC-3, DTS), since a sound packet is one frame to the system's decoders, and an object may hold
/// several or end inside one. FFmpeg parses every ASF sound but AAC for the same reason. Each frame is
/// timed from the object it starts in, a frame after the first of an object by the frames before it.
///
/// **A WMV3 picture that may be shown out of order is timed again** (`VC1PresentationTimes`), since ASF
/// times its objects in the order they are stored.
public struct ASFDemuxer: Sendable {
    public let file: ASFFile
    private var states: [Int: TrackState]
    private let extensions: [Int: [ASFStream.PayloadExtension]]
    /// Where the next packet starts, or `nil` once the packets are done.
    private var nextPacket: UInt64?
    /// Where the last seek wants playback to start, in nanoseconds.
    private var target: Int64?
    /// The simple index, read on the first seek.
    private var index: ASFSimpleIndex??

    /// About how much one read takes, in whole packets.
    static let readSize = 1 << 20

    private struct TrackState: Sendable {
        let stream: ASFStream
        let audio: MediaSampleFormat.Audio?
        /// A WMA stream given no format, whose objects are timed by their superframe headers.
        let wma: WMAConfiguration?
        /// Finds the frames in a sound whose format is given and whose frames carry headers.
        var splitter: AudioFrameSplitter?
        /// When the next frame starts, while one runs over from an object to the next.
        var nextFrameTime: Int64 = 0
        var building: Building?
        var queue: [MediaPacket] = []
        var head = 0
        /// Set by a seek on a picture stream: pieces are passed over until a key frame's first.
        var awaitsKeyframe = false
        /// A WMV3 stream's times as its pictures are shown, where it may hold B-pictures.
        var showing: VC1PresentationTimes?
    }

    /// An object being put together from its pieces.
    private struct Building: Sendable {
        let number: UInt32
        let time: UInt32
        let duration: UInt16?
        let isKeyframe: Bool
        var data: Data
        var written = 0
    }

    /// A demuxer for `streams` of `file`, at its first packet. `formats` gives each sound's format where
    /// it is known, for its packets' durations and frame counts, and such a sound comes out a frame at a
    /// time where its frames carry headers. Without it, every stream comes out an object at a time.
    public init(
        file: ASFFile,
        streams: [ASFStream],
        formats: [Int: MediaSampleFormat.Audio] = [:]
    ) {
        self.file = file
        var states: [Int: TrackState] = [:]
        for stream in streams {
            let audio = formats[stream.number]
            let wma = audio == nil && stream.kind == .audio ? try? WMAConfiguration(stream: stream) : nil
            var state = TrackState(stream: stream, audio: audio, wma: wma)
            if audio != nil, case let .framed(syntax)? = stream.aviTwin.audioPacking(firstFrame: nil) {
                state.splitter = AudioFrameSplitter(syntax: syntax)
            }
            if stream.kind == .video {
                state.showing = VC1PresentationTimes(stream.sampleFormat(firstFrame: nil))
            }
            states[stream.number] = state
        }
        self.states = states
        extensions = Dictionary(
            uniqueKeysWithValues: file.streams.map { ($0.number, $0.payloadExtensions) }
        )
        nextPacket = file.packetSize > 0 ? file.firstPacketOffset : nil
    }

    /// The next object of `track`, or `nil` once the file has no more of it.
    public mutating func next(track: UInt64) throws -> MediaPacket? {
        let number = Int(clamping: track)
        guard states[number] != nil else { return nil }
        while states[number]!.head == states[number]!.queue.count {
            guard let offset = nextPacket, offset < file.packetsEnd else {
                nextPacket = nil
                guard let rest = states[number]!.showing?.flush(target: target), !rest.isEmpty
                else { return nil }
                states[number]!.queue += rest
                break
            }
            nextPacket = try readPackets(at: offset)
        }
        let packet = states[number]!.queue[states[number]!.head]
        states[number]!.head += 1
        if states[number]!.head > 256 {
            states[number]!.queue.removeFirst(states[number]!.head)
            states[number]!.head = 0
        }
        return packet
    }

    /// Start again at `nanoseconds`: at the packet the simple index names for it, or, with no index,
    /// at the packet holding the first piece of `keyTrack`'s last key frame at or before it. Pictures
    /// before the target come back as preroll, and sound that ends before it does not come back.
    public mutating func seek(to nanoseconds: Int64, keyTrack: UInt64?) throws {
        let target = max(0, nanoseconds)
        if index == nil { index = .some(try? file.simpleIndex()) }
        if target == 0 || file.packetSize <= 0 {
            nextPacket = file.packetSize > 0 ? file.firstPacketOffset : nil
        } else if let packet = index??.packet(
            at: target,
            prerollNanoseconds: file.prerollNanoseconds
        ) {
            nextPacket = file.firstPacketOffset + UInt64(packet) * UInt64(file.packetSize)
        } else {
            nextPacket = try packetByWalking(
                to: target,
                keyTrack: keyTrack.map { Int(clamping: $0) }
            )
        }
        self.target = target
        for number in states.keys {
            states[number]!.building = nil
            states[number]!.queue = []
            states[number]!.head = 0
            states[number]!.awaitsKeyframe = states[number]!.stream.kind == .video
            states[number]!.splitter?.reset()
            states[number]!.showing?.reset()
        }
    }

    /// Read the packets from `offset`, about `readSize` of them, and build their objects. Returns where
    /// the next packet starts, or `nil` at the end.
    private mutating func readPackets(at offset: UInt64) throws -> UInt64? {
        let size = file.packetSize
        let count = max(1, Self.readSize / size)
        let wanted = min(UInt64(count * size), file.packetsEnd - offset)
        let bytes = try file.source.read(at: offset, count: Int(wanted))
        guard !bytes.isEmpty else { return nil }
        var position = 0
        while position < bytes.count {
            let rest = bytes.count - position
            let from = bytes.startIndex + position
            let slice = bytes.subdata(in: from..<from + min(size, rest))
            guard let packet = ASFPacket(
                slice,
                packetSize: size,
                minimumSize: Int(file.properties.minimumPacketSize),
                extensions: extensions
            ) else {
                // A broken packet: the next one starts a packet size on.
                position += size
                continue
            }
            // A packet longer than the rest of this read is read again with the next.
            if packet.length > rest, offset + UInt64(bytes.count) < file.packetsEnd, position > 0 { break }
            take(packet.payloads, from: slice)
            position += packet.length
        }
        let next = offset + UInt64(position)
        return next < file.packetsEnd ? next : nil
    }

    /// Put `payloads`' pieces into the objects being built, queueing each object as it completes.
    private mutating func take(_ payloads: [ASFPayload], from bytes: Data) {
        for payload in payloads {
            guard var state = states[payload.stream] else { continue }
            defer { states[payload.stream] = state }
            if state.awaitsKeyframe {
                guard payload.isKeyframe, payload.offset == 0 else { continue }
                state.awaitsKeyframe = false
            }
            let size = Int(payload.objectSize)
            let offset = Int(payload.offset)
            let piece = bytes.subdata(in: (bytes.startIndex + payload.data.lowerBound)..<(
                bytes.startIndex + payload.data.upperBound
            ))
            if payload.offset == 0 || state.building?.number != payload.objectNumber
                || state.building?.data.count != size {
                state.building = nil
                // A piece of an object whose start was not read.
                guard payload.offset == 0, size > 0 else { continue }
                state.building = Building(
                    number: payload.objectNumber,
                    time: payload.time,
                    duration: payload.duration,
                    isKeyframe: payload.isKeyframe,
                    data: Data(count: size)
                )
            }
            guard var building = state.building, offset + piece.count <= size else {
                state.building = nil
                continue
            }
            building.data.replaceSubrange(offset..<offset + piece.count, with: piece)
            building.written += piece.count
            state.building = building
            guard building.written >= size else { continue }
            state.building = nil
            if state.splitter != nil {
                state.queue += frames(building, state: &state)
            } else if let packet = packet(building, state: state) {
                state.queue += state.showing?.push(packet, target: target) ?? [packet]
            }
        }
    }

    /// The finished object `building` as a packet, or `nil` for sound that ends before the target.
    private func packet(_ building: Building, state: TrackState) -> MediaPacket? {
        let stream = state.stream
        let time = (Int64(building.time) - Int64(file.properties.preroll)) * 1_000_000
        var duration: Int64?
        var frameCount: Int?
        if stream.kind == .audio, let audio = state.audio, let pcm = audio.pcm {
            // Uncompressed: as many frames as the object holds.
            let frames = building.data.count / max(1, pcm.bytesPerFrame(channels: audio.channels))
            frameCount = frames
            duration = audio.sampleRate > 0
                ? Int64((Double(frames) * 1_000_000_000 / audio.sampleRate).rounded())
                : nil
        } else if stream.kind == .audio, let wma = state.wma {
            // Never less than it decodes to (WMAConfiguration.frameCount), so a seek keeps the object
            // that holds its target.
            let frames = wma.frameCount(of: building.data) * wma.frameLength
            duration = Int64((Double(frames) * 1_000_000_000 / Double(wma.sampleRate)).rounded())
        } else if stream.kind == .audio {
            duration = state.audio?.packetDuration
            if let frames = state.audio?.framesPerPacket, frames > 0 { frameCount = frames }
        } else {
            duration = building.duration.map { Int64($0) * 1_000_000 } ?? stream.averageFrameDuration
        }
        var isPreroll = false
        if let target, time < target {
            if stream.kind == .video {
                isPreroll = true
            } else if time &+ (duration ?? 0) <= target {
                return nil
            }
        }
        return MediaPacket(
            track: UInt64(stream.number),
            time: time,
            duration: duration,
            data: stream.spread.map { Self.unscramble(building.data, $0) } ?? building.data,
            isKeyframe: stream.kind == .audio || building.isKeyframe,
            frameCount: frameCount,
            isPreroll: isPreroll
        )
    }

    /// The frames the finished sound object `building` completes, each a packet, less those that end
    /// before the target. A frame begun in an earlier object starts where the frame before it ended.
    private func frames(_ building: Building, state: inout TrackState) -> [MediaPacket] {
        guard var splitter = state.splitter else { return [] }
        let stream = state.stream
        var time = splitter.isEmpty
            ? (Int64(building.time) - Int64(file.properties.preroll)) * 1_000_000
            : state.nextFrameTime
        let data = stream.spread.map { Self.unscramble(building.data, $0) } ?? building.data
        var packets: [MediaPacket] = []
        for frame in splitter.append(data) {
            let header = frame.header
            let rate = header.sampleRate > 0 ? Double(header.sampleRate) : state.audio?.sampleRate ?? 0
            let duration = rate > 0 ? Int64((Double(header.samples) * 1e9 / rate).rounded()) : 0
            let start = time
            time += duration
            if let target, start + duration <= target { continue }
            packets.append(MediaPacket(
                track: UInt64(stream.number),
                time: start,
                duration: duration,
                data: Data(frame.data.dropFirst(header.headerLength)),
                isKeyframe: true,
                frameCount: header.samples,
                isPreroll: false
            ))
        }
        state.splitter = splitter
        state.nextFrameTime = time
        return packets
    }
}

extension ASFDemuxer {
    /// The first object of each of `streams`, from the packets in the data object's first `limit`
    /// bytes, for what a format reads from a stream's first frame: an H.264 picture's parameter sets, a
    /// sound's frame header. A stream with no object there is left out.
    public static func firstObjects(
        of file: ASFFile,
        streams: [ASFStream],
        within limit: Int = 4 << 20
    ) throws -> [Int: Data] {
        var demuxer = ASFDemuxer(file: file, streams: streams)
        let end = min(file.packetsEnd, file.firstPacketOffset + UInt64(max(0, limit)))
        while let offset = demuxer.nextPacket, offset < end,
              demuxer.states.values.contains(where: { $0.queue.isEmpty }) {
            demuxer.nextPacket = try demuxer.readPackets(at: offset)
        }
        return demuxer.states.compactMapValues { $0.queue.first?.data }
    }

    /// A scrambled sound object in its order (docs/WINDOWS-MEDIA.md ▸ Objects from payloads): chunk *k*
    /// of the result is chunk *r* + *c* × (packet ÷ chunk) of the object, with *r* = *k* ÷ span and
    /// *c* = *k* mod span. An object of another size than span × packet is left as it is.
    static func unscramble(_ data: Data, _ spread: ASFStream.Spread) -> Data {
        guard data.count == spread.span * spread.packetLength else { return data }
        let chunk = spread.chunkLength
        let perPacket = spread.packetLength / chunk
        var result = Data(count: data.count)
        for index in 0..<data.count / chunk {
            let source = index / spread.span + index % spread.span * perPacket
            result.replaceSubrange(
                index * chunk..<(index + 1) * chunk,
                with: data[data.startIndex + source * chunk..<data.startIndex + (source + 1) * chunk]
            )
        }
        return result
    }

    /// The packet holding the first piece of `keyTrack`'s last key frame at or before `target`, found by
    /// reading every packet's payload headers from the first. With no picture to key on, any stream's
    /// object counts.
    private func packetByWalking(to target: Int64, keyTrack: Int?) throws -> UInt64 {
        let size = file.packetSize
        var best = file.firstPacketOffset
        var offset = file.firstPacketOffset
        let preroll = Int64(file.properties.preroll)
        while offset < file.packetsEnd {
            let wanted = min(UInt64(max(1, Self.readSize / size) * size), file.packetsEnd - offset)
            let bytes = try file.source.read(at: offset, count: Int(wanted))
            guard !bytes.isEmpty else { break }
            var position = 0
            while position < bytes.count {
                let from = bytes.startIndex + position
                let slice = bytes.subdata(in: from..<from + min(size, bytes.count - position))
                let packet = ASFPacket(
                    slice,
                    packetSize: size,
                    minimumSize: Int(file.properties.minimumPacketSize),
                    extensions: extensions
                )
                for payload in packet?.payloads ?? [] where payload.offset == 0
                    && (keyTrack == nil || payload.stream == keyTrack && payload.isKeyframe) {
                    guard (Int64(payload.time) - preroll) * 1_000_000 <= target else { return best }
                    best = offset + UInt64(position)
                }
                position += packet?.length ?? size
            }
            offset += UInt64(position)
        }
        return best
    }
}

extension ASFDemuxer: MediaDemuxing {
    /// ASF's subtitles are not read.
    public mutating func takeRead(track _: UInt64) -> [MediaPacket] { [] }
}
