import Foundation

extension MediaDetails {
    /// What Get Info says of an AVI (PLAN.md §M46 ▸ Slice 1). AVI names no language, no default and no
    /// title in its headers; a stream's name is its `strn`.
    public init(avi file: AVIFile) {
        self.init(container: .avi, duration: file.durationSeconds)
        tracks = file.streams.enumerated().map { index, stream in
            let kind: MediaTrackDetails.Kind = switch stream.kind {
            case .video: .video
            case .audio: .audio
            case .text: .subtitle
            case .other: .other
            }
            let codec = if let video = stream.video {
                MediaCodecName.name(windowsVideoCode: video.compression)
            } else if let audio = stream.audio {
                MediaCodecName.name(windowsAudioTag: audio.formatTag)
            } else {
                stream.handler.trimmingCharacters(in: .whitespaces)
            }
            var track = MediaTrackDetails(position: index + 1, kind: kind, codec: codec)
            track.name = stream.name
            track.isEnabled = stream.isEnabled
            if let video = stream.video {
                var details = VideoDetails(width: video.width, height: video.height)
                details.frameRate = stream.tickSeconds.map { 1 / $0 }
                track.video = details
            }
            if let audio = stream.audio {
                track.audio = Self.audio(audio)
                track.bitRate = audio.averageBytesPerSecond > 0 ? audio.averageBytesPerSecond * 8 : nil
            }
            return track
        }
    }

    /// What Get Info says of an ASF, which a `.wmv` and a `.wma` are (PLAN.md §M46 ▸ Slice 1).
    public init(asf file: ASFFile) {
        self.init(container: .asf, duration: file.durationSeconds)
        tracks = file.streams.enumerated().map { index, stream in
            let kind: MediaTrackDetails.Kind = switch stream.kind {
            case .video: .video
            case .audio: .audio
            case .other: .other
            }
            var track = MediaTrackDetails(
                position: index + 1,
                kind: kind,
                codec: stream.codecName ?? "?"
            )
            track.language = MediaLanguage.primary(stream.language) == nil ? nil : stream.language
            if let video = stream.video {
                var details = VideoDetails(width: video.width, height: video.height)
                details.pixelAspectRatio = stream.pixelAspectRatio
                // In units of 100 ns.
                details.frameRate = stream.averageFrameDuration.flatMap { $0 > 0 ? 10_000_000 / Double(
                    $0
                ) : nil }
                track.video = details
            }
            if let audio = stream.audio {
                track.audio = Self.audio(audio)
                track.bitRate = audio.averageBytesPerSecond > 0 ? audio.averageBytesPerSecond * 8 : nil
            }
            return track
        }
    }

    /// A `WAVEFORMATEX`'s sound. Its bits a sample is a bit depth only for PCM, the two tags that store
    /// samples as they are.
    private static func audio(_ audio: AVIStream.Audio) -> AudioDetails {
        AudioDetails(
            channels: audio.channels > 0 ? audio.channels : nil,
            sampleRate: audio.sampleRate > 0 ? Double(audio.sampleRate) : nil,
            bitDepth: [0x0001, 0x0003].contains(audio.formatTag) && audio.bitsPerSample > 0
                ? audio.bitsPerSample : nil
        )
    }
}
