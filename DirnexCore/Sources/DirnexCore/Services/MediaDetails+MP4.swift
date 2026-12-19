import Foundation

extension MediaDetails {
    /// What Get Info says of an MP4 or a MOV (PLAN.md §M46 ▸ Slice 1), from its own headers rather
    /// than AVFoundation's, so it reads like a Matroska film and says as much of a file AVFoundation
    /// will not open.
    ///
    /// An MP4 has no default flag: a track's being enabled is the nearest it comes, and that is shown
    /// as itself. Its title and the program that wrote it are its tags' (Slice 2).
    public init(mp4 file: MP4File, container: MediaContainer) {
        self.init(
            container: container,
            duration: file.duration,
            title: file.tags.title,
            writingApp: file.encoder,
            encodedDate: file.creationDate
        )
        tags = file.tags
        tracks = file.tracks.enumerated().map { index, track in Self.track(
            track,
            position: index + 1
        ) }
    }

    /// The sample descriptions that hold uncompressed samples, whose sample size is a bit depth. Every
    /// other codec writes 16 there whatever it decodes to.
    private static let pcmFormats: Set<String> = [
        "lpcm", "twos", "sowt", "in24", "in32", "fl32", "fl64", "ipcm", "fpcm", "raw "
    ]

    private static func track(_ track: MP4Track, position: Int) -> MediaTrackDetails {
        let shape = track.shape
        let kind: MediaTrackDetails.Kind = switch track.kind {
        case .picture: .video
        case .sound: .audio
        case .text: .subtitle
        case .other: .other
        }
        var details = MediaTrackDetails(position: position, kind: kind, codec: codecName(track))
        details.language = MediaLanguage.primary(track.language) == nil ? nil : track.language
        details.name = track.name
        details.isEnabled = track.isEnabled
        details.isForced = track.isForced
        details.bitRate = shape.bitRate
        switch kind {
        case .video:
            let profile = VideoCodecProfile.read(
                codec: details.codec,
                configuration: shape.codecConfiguration
            )
            details.profile = profile?.profile
            details.level = profile?.level
            var video = VideoDetails(width: shape.width, height: shape.height)
            video.pixelAspectRatio = shape.pixelAspectRatio
            video.frameRate = shape.frameRate
            video.bitDepth = profile?.bitDepth
            video.dynamicRange = dynamicRange(
                transfer: shape.transfer.flatMap { $0 == 2 ? nil : $0 } ?? profile?.transfer,
                dolbyVision: shape.dolbyVisionConfiguration
            )
            details.video = video
        case .audio:
            details.profile = shape.audioSpecificConfig.flatMap(AACAudioConfiguration.init)?.profileName
            // The codec's own box first. Where it says nothing, as the all-zero `dac3` before an E-AC-3
            // stream does, the description's count above two, which those films' muxer set right
            // (`MP4Track.channels`, PLAN.md §M45 Slices 6 and 7).
            details.audio = AudioDetails(
                channels: shape.channels ?? track.channels,
                sampleRate: shape.sampleRate,
                bitDepth: pcmFormats.contains(track.format) ? shape.bitDepth : nil
            )
        case .subtitle, .other:
            break
        }
        return details
    }

    /// The codec by the sample description's type, except where `mp4a` carries MP3 (object types 0x69
    /// and 0x6B), as FFmpeg writes an MP3 into an MP4.
    private static func codecName(_ track: MP4Track) -> String {
        if track.format == "mp4a", let type = track.shape.objectType, type == 0x69 || type == 0x6B {
            return "MP3"
        }
        let code = track.format.unicodeScalars.reduce(UInt32(0)) { $0 << 8 | ($1.value & 0xFF) }
        return MediaCodecName.name(for: code)
    }
}
