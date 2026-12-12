import Foundation

/// One stream of an ASF file, from its stream properties and extended stream properties (PLAN.md §M44
/// ▸ Slice 1, docs/WINDOWS-MEDIA.md ▸ ASF).
///
/// A sound's format is a `WAVEFORMATEX` and a picture's a `BITMAPINFOHEADER`, the same two an AVI
/// holds, so they are read into AVI's shapes and the formats the system decodes come from AVI's rules
/// (`sampleFormat(firstFrame:)`).
public struct ASFStream: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case video
        case audio
        /// A JFIF picture, a command stream, DVR-MS's wrapped header, or a type not known here.
        case other
    }

    /// How a sound's objects are scrambled (the audio spread): `span` virtual packets of
    /// `packetLength` bytes, interleaved in chunks of `chunkLength`. Kept only where unscrambling
    /// applies, with a span over 1.
    public struct Spread: Equatable, Sendable {
        public let span: Int
        public let packetLength: Int
        public let chunkLength: Int
    }

    /// An extension each payload's replicated data carries for this stream, in order: its GUID, and its
    /// size, or `nil` where each payload states it in 16 bits of its own.
    struct PayloadExtension: Equatable, Sendable {
        let id: ASFGUID
        let size: Int?
    }

    /// The stream's number, 1 to 127, which its payloads carry.
    public var number = 0
    public var kind: Kind = .other
    public var isEncrypted = false
    public var video: AVIStream.Video?
    public var audio: AVIStream.Audio?
    /// What follows the format's fixed header: WMV3's sequence header, WMA's flags.
    public var extraData = Data()
    public var spread: Spread?
    /// An RFC 1766 tag from the language list (`en-us`), or `nil`.
    public var language: String?
    /// How wide a pixel is shown against how tall, from the metadata's `AspectRatioX` and `Y`.
    public var pixelAspectRatio: MediaSampleFormat.PixelAspectRatio?
    /// The average time a picture lasts, in nanoseconds, from the extended stream properties.
    public var averageFrameDuration: Int64?
    var payloadExtensions: [PayloadExtension] = []

    public init() {}

    /// The stream as an AVI's, for AVI's format rules.
    var aviTwin: AVIStream {
        var twin = AVIStream()
        twin.number = number
        twin.kind = switch kind {
        case .video: .video
        case .audio: .audio
        case .other: .other("")
        }
        twin.video = video
        twin.audio = audio
        twin.extraData = extraData
        return twin
    }

    /// What a decoder needs for this stream, by the rules an AVI stream with the same format follows
    /// (`AVIStream.sampleFormat(firstFrame:)`), or `nil` for a codec not handled there, WMV other than
    /// WMV1 and WMV3 and WMA among them, and for an encrypted stream. WMV3 is the core's to decode
    /// (`VC1VisualDecoder`, PLAN.md §M44 ▸ Slice 4), with its sequence header from the format, and so
    /// are MS-MPEG-4 v3 and WMV1 (`MSMPEG4VisualDecoder`, §M45 ▸ Slices 2 and 3), which the AVI rules
    /// already name.
    public func sampleFormat(firstFrame: Data?) -> MediaSampleFormat? {
        guard !isEncrypted, let format = aviTwin.sampleFormat(firstFrame: firstFrame) ?? wmv3Format
        else { return nil }
        if case var .video(picture) = format, let pixelAspectRatio {
            picture.pixelAspectRatio = pixelAspectRatio
            return .video(picture)
        }
        return format
    }

    /// A WMV3 picture's format: its size, and the sequence header its format's extra bytes hold.
    private var wmv3Format: MediaSampleFormat? {
        guard let video, video.compression == "WMV3", !extraData.isEmpty else { return nil }
        return .video(.init(
            codec: VC1VisualDecoder.codec,
            width: video.width,
            height: video.height,
            atoms: [VC1VisualDecoder.sequenceAtom: extraData]
        ))
    }

    /// The format's codec, as the card names it.
    public var codecName: String? {
        if let video { return MediaCodecName.name(windowsVideoCode: video.compression) }
        if let audio { return MediaCodecName.name(windowsAudioTag: audio.formatTag) }
        return nil
    }
}

extension ASFStream: MediaPlaybackTrack {
    public var isPicture: Bool { kind == .video }
    public var isSound: Bool { kind == .audio }
    /// An encrypted stream is listed and never played.
    public var isEnabled: Bool { !isEncrypted }
    /// ASF marks no stream as the one to play.
    public var isDefault: Bool { false }
    public var soundLanguage: String? { language }
    public var isSecondarySound: Bool { false }
    /// ASF gives a stream no name of its own.
    public var name: String? { nil }
}

public typealias ASFPlaybackPlan = MediaPlaybackPlan<ASFStream>

extension MediaSummary {
    /// What Quick View's header and card say of an ASF file, from its own header, since AVFoundation
    /// reports nothing about a file it refuses (PLAN.md §M44 ▸ Slice 1): its length, its first
    /// picture's size, and its streams' codecs.
    public init(asf file: ASFFile) {
        self.init(duration: file.durationSeconds)
        for stream in file.streams {
            guard let name = stream.codecName else { continue }
            if let video = stream.video {
                videoCodecs.append(name)
                if pictureSize == nil, video.width > 0, video.height > 0 {
                    pictureSize = PictureSize(width: video.width, height: video.height)
                }
            } else {
                audioCodecs.append(name)
            }
        }
    }
}
