import Foundation

/// Hands out the objects of the streams being played, each stream in its own order (PLAN.md §M44 ▸
/// Slice 1, docs/WINDOWS-MEDIA.md ▸ Objects from payloads).
///
/// An ASF file interleaves its streams packet by packet, and a picture runs over many packets: the WMV
/// sample's key pictures over up to 37 of 8000 bytes. So, as Matroska's demuxer does with a cluster,
/// this reads packets about a megabyte at a time, builds each stream's objects from their pieces, and
/// keeps one stream's finished objects waiting until its renderer asks.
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
        var building: Building?
        var queue: [MediaPacket] = []
        var head = 0
        /// Set by a seek on a picture stream: pieces are passed over until a key frame's first.
        var awaitsKeyframe = false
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
    /// it is known, for its packets' durations and frame counts.
    public init(
        file: ASFFile,
        streams: [ASFStream],
        formats: [Int: MediaSampleFormat.Audio] = [:]
    ) {
        self.file = file
        var states: [Int: TrackState] = [:]
        for stream in streams {
            states[stream.number] = TrackState(stream: stream, audio: formats[stream.number])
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
                return nil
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
            if let packet = packet(building, state: state) { state.queue.append(packet) }
        }
    }

    /// The finished object `building` as a packet, or `nil` for sound that ends before the target.
    private func packet(_ building: Building, state: TrackState) -> MediaPacket? {
        let stream = state.stream
        let time = (Int64(building.time) - Int64(file.properties.preroll)) * 1_000_000
        var duration: Int64?
        var frameCount: Int?
        if stream.kind == .audio {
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

extension ASFDemuxer: MediaDemuxing {}
