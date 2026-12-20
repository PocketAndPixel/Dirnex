import DirnexCore
import Foundation

/// The words Get Info's Video tab puts a film's details in (PLAN.md §M46 ▸ Slice 1): the core reads
/// the numbers, and this says them in the user's language.
///
/// Units come from Foundation wherever it has one (kilobits, kilohertz), so "кбит" and "kbit" need no
/// catalog entry; only the "/s" after a rate and "fps" do. Codec, profile and level names are the
/// specifications' own and stay as they are, written the way MediaInfo writes them ("Main 10@L5.1"),
/// which is the notation people who read such tables already know.
enum FilmDetailsText {
    typealias Field = SoundDetailsText.Field

    /// The container, the length and the whole file's bit rate, for a file of `fileSize` bytes. The Video
    /// and Audio tabs and Quick View's Metadata tab (PLAN.md §M46 ▸ Slice 12) lay them out.
    static func formatFields(_ details: MediaDetails, fileSize: UInt64) -> [Field] {
        var fields = [Field(
            label: String(
                localized: "Container:",
                comment: "Get Info's Video and Audio tabs: the file's format."
            ),
            value: details.container.displayName
        )]
        if let duration = details.duration, duration.isFinite, duration > 0 {
            fields.append(Field(
                label: String(
                    localized: "Duration:",
                    comment: "Get Info's Video and Audio tabs: how long the film or the sound runs."
                ),
                value: Self.duration(duration)
            ))
        }
        if let rate = details.overallBitRate(fileSize: fileSize) {
            fields.append(Field(
                label: String(
                    localized: "Bit rate:",
                    comment: "Get Info's Video and Audio tabs: the whole file's bits a second, all tracks together."
                ),
                value: Self.bitRate(rate)
            ))
        }
        return fields
    }

    /// The title, when it was made, and what made it: as much of each as the file says. A song's title is
    /// among its tags, so the Audio tab asks for the rest alone.
    static func provenanceFields(_ details: MediaDetails, includesTitle: Bool = true) -> [Field] {
        var fields: [Field] = []
        if includesTitle, let title = details.title, !title.isEmpty {
            fields.append(Field(
                label: String(
                    localized: "Title:",
                    comment: "Get Info's Video, Audio, Image and PDF tabs: the title the file gives itself."
                ),
                value: title
            ))
        }
        if let date = details.encodedDate {
            fields.append(Field(
                label: String(
                    localized: "Encoded:",
                    comment: "Get Info's Video and Audio tabs: when the file says it was made."
                ),
                value: date.formatted(date: .abbreviated, time: .shortened)
            ))
        }
        if let application = details.writingApp, !application.isEmpty {
            fields.append(Field(
                label: String(
                    localized: "Application:",
                    comment: "Get Info's Video, Audio, Image and PDF tabs: the program that wrote the file."
                ),
                value: application
            ))
        }
        if let library = details.muxingApp, !library.isEmpty, library != details.writingApp {
            fields.append(Field(
                label: String(
                    localized: "Library:",
                    comment: "Get Info's Video and Audio tabs: the library under the writing program, \"libebml\"."
                ),
                value: library
            ))
        }
        return fields
    }

    /// "1:23:45", or "0:01:30" for a short one.
    static func duration(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded()).formatted(.time(pattern: .hourMinuteSecond))
    }

    /// "640 kb/s" below a megabit, "15.6 Mb/s" above, and "11 bit/s" below a kilobit, where a
    /// subtitle track is: the kilobits would round it to nothing (seen live, every SubRip track of a
    /// film reading "0 kb/s").
    static func bitRate(_ bits: Int) -> String {
        let (unit, scale): (UnitInformationStorage, Double) = switch bits {
        case ..<1000: (.bits, 1)
        case ..<1_000_000: (.kilobits, 1000)
        default: (.megabits, 1_000_000)
        }
        let amount = Measurement(value: Double(bits) / scale, unit: unit).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(bits < 1_000_000 ? 0 : 1))
            )
        )
        // The queue bar's key, with its comment word for word, since a translator sees one of the two
        // (docs/NOTES.md ▸ Localization). "/s" is the same after bits as after bytes.
        return String(
            localized: "\(amount)/s",
            comment: "Queue-bar throughput readout; %@ is a byte count, e.g. “1.2 MB/s”."
        )
    }

    /// "23.976 fps", "25 fps".
    static func frameRate(_ rate: Double) -> String {
        let number = rate.formatted(.number.precision(.fractionLength(0...3)))
        return String(
            localized: "\(number) fps",
            comment: "Get Info's Video tab: frames a second; %@ is the number, \"23.976\"."
        )
    }

    /// "48 kHz", "44.1 kHz".
    static func sampleRate(_ rate: Double) -> String {
        Measurement(value: rate / 1000, unit: UnitFrequency.kilohertz).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0...1))
            )
        )
    }

    /// "10-bit".
    static func bitDepth(_ bits: Int) -> String {
        String(
            localized: "\(bits)-bit",
            comment: "Get Info's Video, Audio and Image tabs: bits a sample or a colour channel; %lld is 8, 10, 24."
        )
    }

    /// "1920 × 1080".
    static func size(_ video: VideoDetails) -> String {
        "\(video.width) × \(video.height)"
    }

    /// "16:9" for a usual shape, "2.40:1" for any other.
    static func aspectRatio(_ ratio: VideoDetails.AspectRatio) -> String {
        if let (horizontal, vertical) = ratio.wholeNumbers { return "\(horizontal):\(vertical)" }
        return ratio.value.formatted(.number.precision(.fractionLength(2))) + ":1"
    }

    /// What the picture's transfer says beyond SDR: "HDR (PQ)", "HDR (HLG)", "Dolby Vision, profile 8".
    static func dynamicRange(_ range: VideoDetails.DynamicRange) -> String {
        switch range {
        case .perceptualQuantizer: "HDR (PQ)"
        case .hybridLogGamma: "HDR (HLG)"
        case let .dolbyVision(profile?):
            String(
                localized: "Dolby Vision, profile \(profile)",
                comment: "Get Info's Video tab: a Dolby Vision picture; %lld is its profile, 5, 7 or 8."
            )
        // A brand, the same in every language.
        case .dolbyVision(nil): "Dolby Vision"
        }
    }

    /// "Video", "Audio", "Subtitle", "Data".
    static func kind(_ kind: MediaTrackDetails.Kind) -> String {
        switch kind {
        case .video:
            String(
                localized: "Video",
                comment: "Get Info: the tab with a film's tracks, and the kind of a picture track in its table."
            )
        case .audio:
            String(
                localized: "Audio",
                comment: "Get Info: the tab with a song's tags, and the kind of a sound track in a film's table."
            )
        case .subtitle:
            String(
                localized: "Subtitle",
                comment: "Get Info's Video tab: the kind of a subtitle track."
            )
        case .other:
            String(
                localized: "Data",
                comment: "Get Info's Video tab: the kind of a track that is neither picture, sound nor text."
            )
        }
    }

    /// The codec with its profile and level: "HEVC Main 10@L5.1", "AAC LC", and "HE-AAC v2" rather than
    /// "AAC HE-AAC v2", whose profile already names the codec. An MPEG-2 level is a name, "Main@Main".
    static func codec(_ track: MediaTrackDetails) -> String {
        guard var profile = track.profile else { return track.codec }
        if let level = track.level {
            profile += level.first?.isNumber == true ? "@L\(level)" : "@\(level)"
        }
        return profile.contains(track.codec) ? profile : "\(track.codec) \(profile)"
    }

    /// The table's first line of a track: what it is coded as and its shape. "HEVC Main 10@L5.1 ·
    /// 3840 × 2160 · 16:9 · 23.976 fps", "E-AC-3 · 5.1 · 48 kHz", "SubRip".
    static func summary(_ track: MediaTrackDetails) -> String {
        var parts = [codec(track)]
        if let video = track.video {
            if video.width > 0, video.height > 0 { parts.append(size(video)) }
            if let ratio = video.aspectRatio { parts.append(aspectRatio(ratio)) }
            if let rate = video.frameRate, rate.isFinite, rate > 0 { parts.append(frameRate(rate)) }
        }
        if let audio = track.audio {
            if let channels = audio.channels { parts.append(
                QuickViewSoundTrack.channelLayout(channels)
            ) }
            if let rate = audio.sampleRate, rate > 0 { parts.append(sampleRate(rate)) }
        }
        return parts.joined(separator: " · ")
    }

    /// The second line: depth, range, scan, rate and flags. "10-bit · HDR (PQ) · 15.6 Mb/s · Default".
    static func particulars(_ track: MediaTrackDetails) -> String {
        var parts: [String] = []
        if let depth = track.video?.bitDepth ?? track.audio?.bitDepth { parts.append(bitDepth(depth)) }
        if let range = track.video?.dynamicRange { parts.append(dynamicRange(range)) }
        if track.video?.scan == .interlaced {
            parts.append(String(
                localized: "Interlaced",
                comment: "Get Info's Video tab: a picture coded as two fields a frame."
            ))
        }
        if let rate = track.bitRate { parts.append(bitRate(rate)) }
        parts += flags(track)
        return parts.joined(separator: " · ")
    }

    /// The flags the file sets on the track, in the order a player weighs them.
    static func flags(_ track: MediaTrackDetails) -> [String] {
        var flags: [String] = []
        if !track.isEnabled {
            flags.append(String(
                localized: "Disabled",
                comment: "Get Info's Video tab: a track the file marks as not to be played."
            ))
        }
        if track.isDefault {
            flags.append(String(
                localized: "Default",
                comment: "Get Info's Video tab: the track a player picks unless told otherwise."
            ))
        }
        if track.isForced {
            flags.append(String(
                localized: "Forced",
                comment: "Get Info's Video tab: subtitles shown whatever the viewer chose (signs, foreign lines)."
            ))
        }
        if track.isCommentary {
            flags.append(String(
                localized: "Commentary",
                comment: "Get Info's Video tab: a sound track of people talking over the film."
            ))
        }
        if track.isHearingImpaired {
            flags.append(String(
                localized: "For the hard of hearing",
                comment: "Get Info's Video tab: subtitles that also describe sounds (SDH)."
            ))
        }
        if track.isVisualImpaired {
            flags.append(String(
                localized: "Audio description",
                comment: "Get Info's Video tab: a sound track that describes the picture for blind viewers."
            ))
        }
        return flags
    }

    /// The language column's first line: "Russian", or nothing for a track that names none.
    static func language(_ track: MediaTrackDetails) -> String {
        track.language.flatMap { QuickViewSoundTrack.languageName($0) } ?? ""
    }
}
