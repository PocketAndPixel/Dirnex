import Foundation

extension MediaSampleFormat.Audio {
    /// What WMA of `configuration` decodes to through `WMADecodingDemuxer`: 32-bit float PCM at the
    /// stream's rate, its one or two channels interleaved.
    public static func decodedWMA(_ configuration: WMAConfiguration) -> MediaSampleFormat.Audio {
        MediaSampleFormat.Audio(
            formatID: MediaSampleFormat.code("lpcm"),
            sampleRate: Double(configuration.sampleRate),
            channels: configuration.channels,
            framesPerPacket: 1,
            pcm: .init(bitsPerSample: 32, isFloat: true, isBigEndian: false)
        )
    }
}

extension WMAConfiguration {
    /// How many frames `object` gives at most, read from its packets' superframe headers without
    /// decoding them: one a packet without the reservoir, and with it the count each header states,
    /// which is one more than the frames a packet finishes when nothing was held before it
    /// (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Superframes). The ASF demuxer times an object by it.
    public func frameCount(of object: Data) -> Int {
        let packets = object.count / blockAlign
        guard usesReservoir else { return packets }
        return (0..<packets).reduce(0) { count, packet in
            count + Int(object[object.startIndex + packet * blockAlign] & 0x0F)
        }
    }
}

/// A demuxer whose WMA tracks come out decoded (PLAN.md §M44 ▸ Slice 2): each packet of one is the
/// sound an object completes, as 32-bit float PCM in the format `decodedWMA` gives, and every other
/// track passes through.
///
/// It gives what FFmpeg gives (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Output). The first two frames after the
/// start or a seek are dropped, since the overlap and the reservoir have not settled, and what is left
/// is timed from where the dropped frames began. At the end the frame the decoder still holds comes out
/// as one more packet.
///
/// The packets are timed by their samples (`MediaSampleClock`), since ASF times a superframe loosely:
/// the WMV sample's second object is stated 46 ms, a frame, before where its first ends. An object
/// whose packets do not decode gives nothing, and the clock starts again from the next one's time.
public struct WMADecodingDemuxer: MediaDemuxing {
    private var base: any MediaDemuxing
    private var tracks: [UInt64: Track]

    private struct Track: Sendable {
        let format: MediaSampleFormat.Audio
        var decoder: WMADecoder
        var clock: MediaSampleClock
        /// Samples a channel still to drop after the start or a seek.
        var dropping: Int
        var hasEnded = false

        init(_ configuration: WMAConfiguration) {
            format = .decodedWMA(configuration)
            decoder = WMADecoder(configuration)
            clock = MediaSampleClock(sampleRate: Double(configuration.sampleRate))
            dropping = 2 * configuration.frameLength
        }

        mutating func reset() {
            decoder.reset()
            clock = MediaSampleClock(sampleRate: format.sampleRate)
            dropping = 2 * decoder.configuration.frameLength
            hasEnded = false
        }
    }

    /// `base` with the tracks in `decoding` decoded, each by its stream's configuration.
    public init(_ base: any MediaDemuxing, decoding configurations: [UInt64: WMAConfiguration]) {
        self.base = base
        tracks = configurations.mapValues { Track($0) }
    }

    public mutating func next(track number: UInt64) throws -> MediaPacket? {
        guard var track = tracks[number] else { return try base.next(track: number) }
        defer { tracks[number] = track }
        let channels = track.format.channels
        while true {
            var samples: [Float]
            var statedTime: Int64
            var isPreroll = false
            if let packet = try base.next(track: number) {
                samples = track.decoder.decode(packet.data).samples
                statedTime = packet.time
                isPreroll = packet.isPreroll
            } else {
                guard !track.hasEnded else { return nil }
                track.hasEnded = true
                samples = track.decoder.remainder()
                statedTime = track.clock.end ?? 0
            }
            let frames = samples.count / channels
            let dropped = min(track.dropping, frames)
            if dropped > 0 {
                // Dropped samples still run the clock, so what is left is timed from where they began.
                track.dropping -= dropped
                samples.removeFirst(dropped * channels)
                _ = track.clock.place(frames: dropped, statedTime: statedTime)
                statedTime += track.clock.nanoseconds(dropped)
            }
            guard dropped < frames else { continue }
            let (time, duration) = track.clock.place(
                frames: frames - dropped,
                statedTime: statedTime
            )
            return MediaPacket(
                track: number,
                time: time,
                duration: duration,
                data: samples.withUnsafeBytes { Data($0) },
                isKeyframe: true,
                frameCount: frames - dropped,
                isPreroll: isPreroll
            )
        }
    }

    public mutating func seek(to nanoseconds: Int64, keyTrack: UInt64?) throws {
        try base.seek(to: nanoseconds, keyTrack: keyTrack)
        for number in tracks.keys { tracks[number]?.reset() }
    }

    public mutating func takeRead(track: UInt64) -> [MediaPacket] {
        base.takeRead(track: track)
    }

    public mutating func readEarlier(track: UInt64) -> [MediaPacket]? {
        base.readEarlier(track: track)
    }
}
