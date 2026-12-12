import Foundation
import MPEG4Video

/// How a picture's two fields are shown (PLAN.md §M42 ▸ Deinterlacing).
public enum PictureScan: Equatable, Sendable {
    /// Both fields from one moment, or a picture with no fields: shown whole.
    case progressive
    /// Two fields filmed half a picture apart, the top one first or the bottom one.
    case interlaced(topFieldFirst: Bool)
}

extension MediaSampleFormat {
    /// What a track says of its fields before any of its pictures is read (PLAN.md §M42 ▸
    /// Deinterlacing): set on a track whose pictures may be interlaced, each of which then says for
    /// itself (``PictureFieldReader``).
    public struct Interlacing: Equatable, Sendable {
        /// The order the container states, for a picture whose stream states none.
        public var statedTopFieldFirst: Bool?

        public init(statedTopFieldFirst: Bool? = nil) {
            self.statedTopFieldFirst = statedTopFieldFirst
        }
    }
}

/// Reads from each packet of a video track whether its picture is interlaced, and which field is shown
/// first (PLAN.md §M42 ▸ Deinterlacing), for MPEG-2 and H.264, the codecs interlaced pictures come in,
/// and for MPEG-4 Part 2, whose interlaced pictures the core decodes (PLAN.md §M43 ▸ Slice 5).
///
/// VideoToolbox decodes such a picture as one frame with its two fields woven together, and says
/// nothing of them. Measured 2026-12-08 on a PAL MPEG-2 Matroska file: every picture came out tagged as
/// one field, and so did an interlaced x264 stream made from it.
public struct PictureFieldReader: Sendable {
    private enum Stream: Sendable {
        case mpeg2
        case h264(lengthSize: Int)
        case mpeg4(MPEG4Layer)
    }

    private let stream: Stream
    private let statedTopFieldFirst: Bool?
    /// H.264's parameter sets, from the configuration and from any frame that carries them.
    private var order = H264PictureOrder()
    /// MPEG-2's `progressive_sequence`, from the last sequence extension seen.
    private var isProgressiveSequence = false
    /// The order the last coded MPEG-4 plane stated, for a plane that repeats the picture before.
    private var planeTopFieldFirst: Bool?

    /// A reader for the pictures of `format`, or `nil` when none of them can be interlaced.
    public init?(_ format: MediaSampleFormat.Video) {
        guard let interlacing = format.interlacing else { return nil }
        statedTopFieldFirst = interlacing.statedTopFieldFirst
        switch format.codec {
        case MediaSampleFormat.code("mp2v"):
            stream = .mpeg2
        case MediaSampleFormat.code("avc1"):
            guard let record = format.atoms["avcC"], let contents = H264Configuration.contents(
                record
            )
            else { return nil }
            stream = .h264(lengthSize: contents.lengthSize)
            order.learn(contents.units)
        case MediaSampleFormat.code("mp4v"):
            guard let layer = format.atoms["esds"].flatMap(MPEG4Visual.headers(esds:))
                .flatMap({ MPEG4Layer(configuration: [UInt8]($0)) }), layer.interlaced
            else { return nil }
            stream = .mpeg4(layer)
        default:
            return nil
        }
    }

    /// How the picture in `packet`, one frame of the track in the order the file stores them, is shown.
    public mutating func scan(_ packet: Data) -> PictureScan {
        switch stream {
        case .mpeg2: mpeg2Scan(packet)
        case let .h264(lengthSize): h264Scan(packet, lengthSize: lengthSize)
        case let .mpeg4(layer): mpeg4Scan(packet, layer: layer)
        }
    }

    /// MPEG-4 Part 2 states the order in each coded plane of an interlaced layer, and has nothing to
    /// say a picture of it is progressive: FFmpeg marks every one interlaced. Measured 2026-12-09 with
    /// `ffprobe -show_frames` on Lavc's interlaced fixtures: every picture interlaced, I, P and B alike,
    /// top field first or not as each plane stated; none of a progressive layer's.
    private mutating func mpeg4Scan(_ packet: Data, layer: MPEG4Layer) -> PictureScan {
        if let topFirst = layer.topFieldFirst([UInt8](packet.prefix(4096))) {
            planeTopFieldFirst = topFirst
        }
        return .interlaced(topFieldFirst: planeTopFieldFirst ?? statedTopFieldFirst ?? true)
    }

    /// MPEG-2 states it for each picture in its coding extension (ISO/IEC 13818-2 §6.3.10):
    /// `progressive_frame`, and for an interlaced picture `top_field_first`, or for one coded as two
    /// field pictures, which field the first of them is (`picture_structure`). A sequence extension
    /// saying `progressive_sequence` makes every picture progressive, and MPEG-1 has no extensions.
    private mutating func mpeg2Scan(_ packet: Data) -> PictureScan {
        let bytes = [UInt8](packet.prefix(4096))
        var afterPicture = false
        for start in MPEG4Visual.startCodes(bytes) {
            let code = bytes[start + 3]
            if code == MPEGVideoSequence.pictureCode {
                if afterPicture { break }
                afterPicture = true
                continue
            }
            guard code == MPEGVideoSequence.extensionCode else { continue }
            var bits = ForwardBitReader(Array(bytes[(start + 4)...].prefix(6)))
            switch bits.read(4) {
            case 1 where !afterPicture:
                _ = bits.read(8)
                let progressive = bits.read(1) == 1
                if !bits.isExhausted { isProgressiveSequence = progressive }
            case 8 where afterPicture:
                _ = bits.read(18)
                let structure = bits.read(2)
                let topFirst = bits.read(1) == 1
                _ = bits.read(7)
                let progressiveFrame = bits.read(1) == 1
                guard !bits.isExhausted, !isProgressiveSequence, !progressiveFrame else {
                    return .progressive
                }
                return switch structure {
                case 1: .interlaced(topFieldFirst: true)
                case 2: .interlaced(topFieldFirst: false)
                default: .interlaced(topFieldFirst: topFirst)
                }
            default:
                continue
            }
        }
        return .progressive
    }

    /// H.264, read as FFmpeg reads it (ITU-T H.264 §D.2.3, §8.2.1). Whether a picture is interlaced: its
    /// timing message says, where the sequence says pictures carry one (`pic_struct`): a frame, a
    /// film frame with a field repeated (soft telecine), or one shown two or three times is
    /// progressive. Without one, a picture is interlaced when it codes a field, or is a frame whose
    /// macroblock pairs may be coded as fields (MBAFF); a frame coded whole is progressive, which is
    /// what x264's `--fake-interlaced` makes of a progressive film.
    ///
    /// Which field comes first: the fields' counts say, and the timing message only where they are
    /// alike. Measured 2026-12-08 on an x264 stream that FFmpeg's libx264 wrapper wrote with `bff=1`
    /// from a top-first source: its timing messages said bottom first on 36 of its 100 pictures, its
    /// counts said top first on all 100, and FFmpeg's `idet` found all 100 top first by their content.
    /// Where neither says, the order the container states, or top first, as HD broadcasts are made.
    private mutating func h264Scan(_ packet: Data, lengthSize: Int) -> PictureScan {
        guard let units = H264NALUnits.lengthPrefixed(packet, lengthSize: lengthSize) else {
            return .progressive
        }
        order.learn(units)
        guard let sequence = order.sequence, !sequence.frameMacroblocksOnly else { return .progressive }
        let structure = sequence.pictureStructurePresent
            ? units.lazy.compactMap { Self.pictureStructure($0, sequence: sequence) }.first
            : nil
        let picture = order.picture(in: units)
        switch structure {
        case 0, 5, 6, 7, 8: return .progressive
        case 1, 2, 3, 4: break
        default:
            guard let picture, picture.isField || sequence.macroblockAdaptiveFields else { return .progressive }
        }
        let stated: Bool? = switch structure {
        case 1, 3: true
        case 2, 4: false
        default: nil
        }
        return .interlaced(
            topFieldFirst: picture?.topFieldFirst ?? stated ?? statedTopFieldFirst ?? true
        )
    }

    /// `pic_struct` from the picture timing message in `unit`, if it is an SEI unit holding one
    /// (§D.1.3): after the two delays, when the sequence describes a reference decoder.
    static func pictureStructure(_ unit: Data, sequence: H264SequenceParameters) -> Int? {
        guard H264NALUnits.type(unit) == 6 else { return nil }
        let payload = H264NALUnits.payload(unit, limit: 4096)
        var index = 0
        func number() -> Int? {
            var value = 0
            while index < payload.count, payload[index] == 0xFF {
                value += 255
                index += 1
            }
            guard index < payload.count else { return nil }
            value += Int(payload[index])
            index += 1
            return value
        }
        // Messages follow one another up to the unit's closing bit.
        while index < payload.count, payload[index] != 0x80 {
            guard let type = number(), let size = number() else { return nil }
            if type == 1 {
                var bits = ForwardBitReader(Array(payload[index...].prefix(size)))
                _ = bits.read(sequence.pictureTimingDelayBits)
                let structure = bits.read(4)
                return bits.isExhausted ? nil : structure
            }
            index += size
        }
        return nil
    }
}

extension MPEG4Visual {
    /// Whether the layer in `configuration` may code its pictures as fields: its `interlaced` bit.
    static func mayHoldFields(_ configuration: Data?) -> Bool {
        configuration.flatMap { MPEG4Layer(configuration: [UInt8]($0)) }?.interlaced == true
    }
}
