import Foundation

extension MediaDetails {
    /// What Get Info says of a Matroska or WebM file (PLAN.md §M46 ▸ Slice 1), from its head and, for
    /// each track's bit rate, the statistics mkvmerge wrote at its end (`trackStatistics()`).
    public init(matroska file: MatroskaFile, statistics: [UInt64: MatroskaTrackStatistics] = [:]) {
        self.init(
            container: file.container,
            duration: file.info.durationSeconds,
            title: file.info.title,
            writingApp: file.info.writingApp,
            muxingApp: file.info.muxingApp,
            encodedDate: file.info.dateUTC
        )
        tracks = file.tracks.enumerated().map { index, track in
            Self.track(
                track,
                position: index + 1,
                statistics: track.uid.flatMap { statistics[$0] },
                duration: file.info.durationSeconds
            )
        }
    }

    private static func track(
        _ track: MatroskaTrack,
        position: Int,
        statistics: MatroskaTrackStatistics?,
        duration: Double?
    ) -> MediaTrackDetails {
        let kind: MediaTrackDetails.Kind = switch track.kind {
        case .video: .video
        case .audio: .audio
        case .subtitle: .subtitle
        default: .other
        }
        var details = MediaTrackDetails(
            position: position,
            kind: kind,
            codec: MediaCodecName.name(
                matroskaCodecID: track.codecID,
                codecPrivate: track.codecPrivate
            )
        )
        details.language = MediaLanguage.primary(track.language) == nil ? nil : track.language
        details.name = track.name
        details.isEnabled = track.isEnabled
        details.isDefault = track.isDefault
        details.isForced = track.isForced
        details.isCommentary = track.isCommentary
        details.isHearingImpaired = track.isHearingImpaired
        details.isVisualImpaired = track.isVisualImpaired
        details.bitRate = statistics?.bitRate.flatMap { $0 > 0 ? $0 : nil }
        if kind == .video, let video = track.video {
            let profile = VideoCodecProfile.read(
                codec: details.codec,
                configuration: track.codecPrivate
            )
            details.profile = profile?.profile
            details.level = profile?.level
            details.video = Self.video(
                video,
                of: track,
                profile: profile,
                statistics: statistics,
                duration: duration
            )
        }
        if kind == .audio, let audio = track.audio {
            details.audio = Self.audio(audio, codecID: track.codecID)
            if track.codecID.hasPrefix("A_AAC"), let config = track.codecPrivate.flatMap(
                AACAudioConfiguration.init
            ) {
                details.profile = config.profileName
            }
        }
        return details
    }

    private static func video(
        _ video: MatroskaTrack.Video,
        of track: MatroskaTrack,
        profile: VideoCodecProfile?,
        statistics: MatroskaTrackStatistics?,
        duration: Double?
    ) -> VideoDetails {
        var details = VideoDetails(
            width: Int(clamping: video.pixelWidth),
            height: Int(clamping: video.pixelHeight)
        )
        details.pixelAspectRatio = video.pixelAspectRatio
        // A frame's length in nanoseconds; failing that, mkvmerge's count of frames over the film.
        if let frame = track.defaultDuration, frame > 0 {
            details.frameRate = 1_000_000_000 / Double(frame)
        } else if let frames = statistics?.frameCount, frames > 0, let duration, duration > 0 {
            details.frameRate = Double(frames) / duration
        }
        details.scan = switch video.flagInterlaced {
        case 1: .interlaced
        case 2: .progressive
        default: nil
        }
        let statedDepth = video.colour?.bitsPerChannel.flatMap { $0 > 0 ? Int(clamping: $0) : nil }
        details.bitDepth = statedDepth ?? profile?.bitDepth
        details.dynamicRange = dynamicRange(
            // 2 is "unspecified", which leaves the stream's own parameters to say.
            transfer: video.colour?.transfer.flatMap { $0 == 2 ? nil : Int(clamping: $0) } ?? profile?.transfer,
            dolbyVision: track.dolbyVisionConfiguration
        )
        return details
    }

    /// The codecs that keep no samples as such, whose `BitDepth` is only what the muxer's decoder gave
    /// out: FFmpeg writes 32 for AC-3, its decoder's float.
    private static let lossyAudio = [
        "A_AAC",
        "A_AC3",
        "A_EAC3",
        "A_MPEG/",
        "A_OPUS",
        "A_VORBIS",
        "A_REAL",
        "A_ATRAC"
    ]

    private static func audio(_ audio: MatroskaTrack.Audio, codecID: String) -> AudioDetails {
        let isLossy = lossyAudio.contains { codecID.hasPrefix($0) }
        return AudioDetails(
            channels: audio.channels > 0 ? Int(clamping: audio.channels) : nil,
            sampleRate: audio.outputSamplingFrequency ?? audio.samplingFrequency,
            bitDepth: isLossy ? nil : audio.bitDepth.flatMap { $0 > 0 ? Int(clamping: $0) : nil }
        )
    }

    /// Dolby Vision where a record says so, with the profile from its third byte; otherwise PQ (16) or
    /// HLG (18) where the transfer is one of them. Anything else says nothing more than SDR does.
    static func dynamicRange(transfer: Int?, dolbyVision: Data?) -> VideoDetails.DynamicRange? {
        if let dolbyVision {
            let bytes = [UInt8](dolbyVision)
            return .dolbyVision(profile: bytes.count >= 4 ? Int(bytes[2] >> 1) : nil)
        }
        return switch transfer {
        case 16: .perceptualQuantizer
        case 18: .hybridLogGamma
        default: nil
        }
    }
}
