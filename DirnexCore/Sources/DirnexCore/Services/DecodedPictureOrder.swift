import Foundation

/// Puts the pictures a decoder gives out back in the order they are shown (PLAN.md §M42 ▸ Playback
/// over a share), for a player that decodes its pictures itself and hands a display layer finished
/// ones.
///
/// A file stores its pictures in decoding order, and VideoToolbox gives each one out as soon as it is
/// decoded, still in that order. Measured 2026-12-07 on an x265 episode: 254 of 715 pictures came out
/// after one shown later, with asynchronous decoding and without. An x265 picture can be decoded
/// fourteen places ahead of where it is shown, so the next picture to show is known only once every
/// packet that could be shown before it has been decoded.
///
/// So the packets are read `lookahead` ahead of the decoder, and a decoded picture is shown once no
/// packet read and not yet answered is shown before it. HEVC and H.264 hold at most 16 pictures for
/// reordering, which is what `lookahead` covers. A picture before a seek's target is decoded and let go
/// here, never shown.
public struct DecodedPictureOrder<Picture> {
    /// A picture to show, with the time and length of the packet it came from.
    public struct Shown {
        public let time: Int64
        public let duration: Int64?
        public let picture: Picture
    }

    /// How many packets are read ahead of the one being decoded.
    public let lookahead: Int
    /// Packets read and not yet handed to the decoder, in file order.
    private var unsent: [(number: Int, packet: MediaPacket)] = []
    /// Packets handed to the decoder that it has not answered yet, by number.
    private var outstanding: [Int: MediaPacket] = [:]
    /// Pictures decoded and not yet shown, in showing order.
    private var decoded: [(packet: MediaPacket, picture: Picture)] = []
    private var nextNumber = 0
    private var ended = false

    public init(lookahead: Int = 16) {
        self.lookahead = max(1, lookahead)
    }

    /// Whether another packet should be read before the next one is decoded.
    public var wantsPacket: Bool {
        !ended && unsent.count < lookahead
    }

    /// A packet read from the file, in file order.
    public mutating func add(_ packet: MediaPacket) {
        unsent.append((nextNumber, packet))
        nextNumber += 1
    }

    /// The file has no more packets of the track.
    public mutating func endOfTrack() {
        ended = true
    }

    /// The next packet for the decoder and the number its answer goes under, once `lookahead` packets
    /// are read past it or the track has ended.
    public mutating func nextToDecode() -> (number: Int, packet: MediaPacket)? {
        guard let first = unsent.first, ended || unsent.count >= lookahead else { return nil }
        unsent.removeFirst()
        outstanding[first.number] = first.packet
        return first
    }

    /// What the decoder made of packet `number`: its picture, or nothing when it made none. An answer
    /// for a packet from before `reset()` is ignored.
    public mutating func decoded(_ number: Int, picture: Picture?) {
        guard let packet = outstanding.removeValue(forKey: number), let picture else { return }
        let place = decoded.firstIndex { $0.packet.time > packet.time } ?? decoded.count
        decoded.insert((packet, picture), at: place)
    }

    /// The next picture to show, once no packet still to be answered is shown before it. Pictures
    /// before a seek's target are let go on the way.
    ///
    /// Nothing is shown while fewer than `lookahead` packets are read ahead, since the next one read
    /// may be shown first.
    public mutating func nextToShow() -> Shown? {
        guard ended || unsent.count >= lookahead else { return nil }
        while let first = decoded.first {
            if let waiting = earliestWaiting, waiting < first.packet.time { return nil }
            decoded.removeFirst()
            if first.packet.isPreroll { continue }
            return Shown(
                time: first.packet.time,
                duration: first.packet.duration,
                picture: first.picture
            )
        }
        return nil
    }

    /// Whether the track has ended and every picture in it has been shown or let go.
    public var isFinished: Bool {
        ended && unsent.isEmpty && outstanding.isEmpty && decoded.isEmpty
    }

    /// Drop everything, as for a seek. Numbers carry on, so a late answer from before is ignored.
    public mutating func reset() {
        unsent = []
        outstanding = [:]
        decoded = []
        ended = false
    }

    /// The earliest time among the packets read and not yet answered.
    private var earliestWaiting: Int64? {
        let times = unsent.map(\.packet.time) + outstanding.values.map(\.time)
        return times.min()
    }
}

extension DecodedPictureOrder.Shown: Sendable where Picture: Sendable {}
extension DecodedPictureOrder: Sendable where Picture: Sendable {}
