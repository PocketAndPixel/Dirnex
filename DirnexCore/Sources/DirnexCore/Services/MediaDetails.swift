import Foundation

/// What Get Info's Video tab says of a film (PLAN.md §M46 ▸ Slice 1): its container, length, title and
/// the program that wrote it, and every track with its codec, language, name, flags and shape.
///
/// Built from the core's own readers (`MatroskaFile`, `MP4File`, `AVIFile`, `ASFFile`), so a film reads
/// alike whichever container holds it, and one AVFoundation refuses says as much as one it plays. Every
/// part is optional, since a muxer may leave any of it out. Numbers stay numbers here: the app words
/// them and formats them for the user's language.
public struct MediaDetails: Equatable, Sendable {
    public var container: MediaContainer
    /// The length in seconds.
    public var duration: Double?
    public var title: String?
    /// The program that wrote the file ("mkvmerge v97.0 ('You Don't Have A Clue') 64-bit").
    public var writingApp: String?
    /// The library under it, where the file names both ("libebml v1.4.5 + libmatroska v1.7.1").
    public var muxingApp: String?
    /// When the file says it was made: Matroska's `DateUTC`, an MP4's movie header creation time.
    public var encodedDate: Date?
    /// In the file's order.
    public var tracks: [MediaTrackDetails]
    /// What a song says of itself, and an MP4 film (PLAN.md §M46 ▸ Slice 2). Empty for a Matroska, AVI
    /// or ASF file, whose tags are not read.
    public var tags = MediaTags()

    public init(
        container: MediaContainer,
        duration: Double? = nil,
        title: String? = nil,
        writingApp: String? = nil,
        muxingApp: String? = nil,
        encodedDate: Date? = nil,
        tracks: [MediaTrackDetails] = []
    ) {
        self.container = container
        self.duration = duration
        self.title = title
        self.writingApp = writingApp
        self.muxingApp = muxingApp
        self.encodedDate = encodedDate
        self.tracks = tracks
    }

    /// Bits a second over the whole file, its every byte over its length, or `nil` with no length.
    public func overallBitRate(fileSize: UInt64) -> Int? {
        guard let duration, duration.isFinite, duration > 0 else { return nil }
        let rate = Double(fileSize) * 8 / duration
        return rate < Double(Int.max) ? Int(rate.rounded()) : nil
    }
}

/// One track of a film (`MediaDetails`).
public struct MediaTrackDetails: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case video
        case audio
        case subtitle
        case other
    }

    /// The track's place in the file, counted from 1.
    public var position: Int
    public var kind: Kind
    /// What the codec is called (`MediaCodecName`), not translated.
    public var codec: String
    /// The codec's profile as its configuration names it ("High", "Main 10"), not translated.
    public var profile: String?
    /// The codec's level ("4.1").
    public var level: String?
    /// The language as the file spells it, ISO 639-2 or BCP 47, or `nil` where it names none, which
    /// includes `und`.
    public var language: String?
    public var name: String?
    public var isEnabled = true
    public var isDefault = false
    public var isForced = false
    public var isCommentary = false
    public var isHearingImpaired = false
    public var isVisualImpaired = false
    /// Bits a second, where the file states it: mkvmerge's statistics, an MP4's decoder
    /// configuration, an AVI's or an ASF's average bytes a second.
    public var bitRate: Int?
    /// Whether `bitRate` is an average over a rate that varies, where the file says: an MP3's does.
    public var isVariableBitRate: Bool?
    public var video: VideoDetails?
    public var audio: AudioDetails?

    public init(position: Int, kind: Kind, codec: String) {
        self.position = position
        self.kind = kind
        self.codec = codec
    }
}

/// A picture's shape (`MediaTrackDetails`).
public struct VideoDetails: Equatable, Sendable {
    public enum Scan: Equatable, Sendable {
        case progressive
        case interlaced
    }

    /// What the picture's transfer says of its brightness, where the file says more than SDR.
    public enum DynamicRange: Equatable, Sendable {
        /// SMPTE ST 2084, which HDR10 and HDR10+ carry.
        case perceptualQuantizer
        case hybridLogGamma
        /// Dolby Vision, with its profile where the configuration record names one.
        case dolbyVision(profile: Int?)
    }

    /// The picture in pixels, as it plays: an MP4 recorded sideways is taller than it is wide here.
    public var width: Int
    public var height: Int
    /// How wide a pixel is shown against how tall, where it is not square.
    public var pixelAspectRatio: MediaSampleFormat.PixelAspectRatio?
    /// Pictures a second, on average.
    public var frameRate: Double?
    public var scan: Scan?
    public var bitDepth: Int?
    public var dynamicRange: DynamicRange?

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// The picture's width over its height as it is shown, or `nil` for a picture with no size.
    public var aspectRatio: AspectRatio? {
        guard width > 0, height > 0 else { return nil }
        var value = Double(width) / Double(height)
        if let pixel = pixelAspectRatio, pixel.horizontal > 0, pixel.vertical > 0 {
            value *= Double(pixel.horizontal) / Double(pixel.vertical)
        }
        return AspectRatio(value: value)
    }

    /// A picture's proportions.
    public struct AspectRatio: Equatable, Sendable {
        /// Width over height.
        public let value: Double

        public init(value: Double) {
            self.value = value
        }

        /// The usual ratios, written as two whole numbers; any other is written as a number to one.
        private static let named: [(Int, Int)] = [
            (1, 1), (5, 4), (4, 3), (3, 2), (16, 10), (16, 9), (2, 1),
            (4, 5), (3, 4), (2, 3), (10, 16), (9, 16)
        ]

        /// How close a picture has to be to a usual ratio to be called by it: 1916 × 1080 is 16:9, and
        /// 1.85:1 is not.
        private static let tolerance = 0.005

        /// The ratio as two whole numbers, `(16, 9)`, when the picture is within half a percent of one
        /// of the usual ones, or `nil`, when it is written as a number to one ("2.40:1").
        public var wholeNumbers: (horizontal: Int, vertical: Int)? {
            for (horizontal, vertical) in Self.named {
                let target = Double(horizontal) / Double(vertical)
                if abs(value - target) / target <= Self.tolerance { return (horizontal, vertical) }
            }
            return nil
        }
    }
}

/// A sound's shape (`MediaTrackDetails`).
public struct AudioDetails: Equatable, Sendable {
    public var channels: Int?
    /// Samples a second after decoding: an HE-AAC track's is twice the one it is stored at.
    public var sampleRate: Double?
    public var bitDepth: Int?

    public init(channels: Int? = nil, sampleRate: Double? = nil, bitDepth: Int? = nil) {
        self.channels = channels
        self.sampleRate = sampleRate
        self.bitDepth = bitDepth
    }
}
