import Foundation
import VC1Video

/// A WMV3 stream's objects, still in the order a decoder takes them, each timed as it is shown (PLAN.md
/// §M44 ▸ Slice 5, app pass), for a sequence that may hold B-pictures.
///
/// A B-picture is stored after the anchor it is shown before, and ASF does not time it by when it is
/// shown. FFmpeg 9.1's muxer gives the objects times that rise in the order they are stored, whatever
/// times it is handed, and the one file from Microsoft's tools reported on does the same
/// (docs/WINDOWS-MEDIA.md ▸ Pictures shown out of order). So the times are handed out again as an
/// AVI's are (`PresentationReorder`, depth 1): anchors count up, a B- or BI-picture sorts after the
/// anchor before the last, and each picture takes the lowest time held. The times held are sorted, so a
/// file that does time each picture as it is shown keeps its times.
///
/// A B-picture before the second anchor since the start or a seek leans on an anchor the decoder never
/// saw, and is let go here, as the decoder would give nothing for it. It still takes its time, the
/// lowest, so the key picture after it is not timed early.
struct VC1PresentationTimes: Sendable {
    private let sequence: VC1Sequence
    /// Each object, or `nil` for a B-picture let go.
    private var window = PresentationReorder<MediaPacket?>(depth: 1)
    private var anchors: Int64 = 0
    private var bidirectionals: Int64 = 0
    private var anchorsSinceStart = 0

    /// Times for a stream of `format`, or `nil` when it is not WMV3 or its sequence holds no
    /// B-pictures: such a stream's objects keep their times.
    init?(_ format: MediaSampleFormat?) {
        guard case let .video(video)? = format, video.codec == VC1VisualDecoder.codec,
              let header = video.atoms[VC1VisualDecoder.sequenceAtom],
              let sequence = VC1Sequence(
                  width: video.width,
                  height: video.height,
                  configuration: [UInt8](header)
              ),
              sequence.maximumBFrames > 0
        else { return nil }
        self.sequence = sequence
    }

    /// Take the stream's next object; out come the objects now timed, in decoding order. Those before
    /// `target` are preroll.
    mutating func push(_ packet: MediaPacket, target: Int64?) -> [MediaPacket] {
        let key: Int64
        var kept: MediaPacket? = packet
        if sequence.isBidirectional(packet.data) {
            bidirectionals += 1
            key = (anchors - 1) << 20 + bidirectionals
            if anchorsSinceStart < 2 { kept = nil }
        } else {
            anchors += 1
            anchorsSinceStart += 1
            bidirectionals = 0
            key = anchors << 20
        }
        return window.push(key: key, tick: packet.time, payload: kept).compactMap { Self.timed(
            $0,
            target
        ) }
    }

    /// Every object still held, at the end of the stream.
    mutating func flush(target: Int64?) -> [MediaPacket] {
        window.flush().compactMap { Self.timed($0, target) }
    }

    /// Drop everything held, for a seek: the B-pictures right after it are let go.
    mutating func reset() {
        window.reset()
        anchorsSinceStart = 0
    }

    private static func timed(_ picture: (payload: MediaPacket?, tick: Int64), _ target: Int64?) -> MediaPacket? {
        guard let packet = picture.payload else { return nil }
        return MediaPacket(
            track: packet.track,
            time: picture.tick,
            duration: packet.duration,
            data: packet.data,
            isKeyframe: packet.isKeyframe,
            frameCount: packet.frameCount,
            isPreroll: target.map { picture.tick < $0 } ?? false
        )
    }
}
