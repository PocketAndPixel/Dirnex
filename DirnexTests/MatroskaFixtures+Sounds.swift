import AVFoundation
import Foundation

/// Films with several sounds, for the sound track tests (PLAN.md §M42 ▸ Sound tracks), in a file of
/// their own so `MatroskaFixtures` stays under SwiftLint's `type_body_length`.
extension MatroskaFixtures {
    /// One sound of `writeFilm`: AAC or Opus, in a language, the file's default or not.
    struct Sound {
        let codecID: String
        let language: String
        var isDefault = false
        var name: String?
    }

    /// A subtitle track: its codec, language, name and flag, and its cues as start and end in
    /// milliseconds with the block's text (PLAN.md §M45 ▸ Slice 4).
    struct Subtitle {
        let codecID: String
        let language: String
        var name: String?
        var isForced = false
        var cues: [Cue] = []
        /// A PGS track's pictures, in place of `cues` (`MatroskaFixtures+Pictures`).
        var pictures: [Picture] = []
    }

    /// A subtitle block: its start and end in milliseconds, and its text.
    struct Cue {
        let start: Int
        let end: Int
        let text: String

        init(_ start: Int, _ end: Int, _ text: String) {
            self.start = start
            self.end = end
            self.text = text
        }
    }

    /// An H.264 Matroska file `seconds` long with `sounds` beside it, numbered from 2 in order, each of
    /// silence (PLAN.md §M42 ▸ Sound tracks), and `subtitles` after them. With `indexed`, there are two
    /// pictures a second, so the feed reads only a few seconds ahead, each a key frame, and the file's
    /// index names each and each subtitle block, as mkvmerge writes it (PLAN.md §M45 ▸ Slice 5).
    nonisolated static func writeFilm(
        to url: URL,
        seconds: Int = 1,
        sounds: [Sound],
        subtitles: [Subtitle] = [],
        indexed: Bool = false
    ) async throws {
        let mp4 = url.deletingPathExtension().appendingPathExtension("source.mp4")
        defer { try? FileManager.default.removeItem(at: mp4) }
        try await QuickViewMediaFixtures.writeMovie(
            to: mp4,
            seconds: seconds,
            frames: indexed ? 2 * seconds : 10,
            everyFrameKey: indexed
        )
        var tracks = [try await h264Track(from: mp4)]
        for (offset, sound) in sounds.enumerated() {
            var track = try soundTrack(sound.codecID, number: UInt64(2 + offset), seconds: seconds)
            track.language = sound.language
            track.isDefault = sound.isDefault
            track.name = sound.name
            tracks.append(track)
        }
        for (offset, subtitle) in subtitles.enumerated() {
            var track = Track(
                number: UInt64(2 + sounds.count + offset),
                isVideo: false,
                codecID: subtitle.codecID,
                codecPrivate: nil,
                packets: try subtitle.cues.map { cue in
                    Packet(
                        data: Data(cue.text.utf8),
                        milliseconds: cue.start,
                        duration: cue.end - cue.start
                    )
                } + packets(subtitle.pictures)
            )
            track.isZlib = subtitle.codecID == "S_HDMV/PGS"
            track.isSubtitle = true
            track.language = subtitle.language
            track.isDefault = false
            track.name = subtitle.name
            track.isForced = subtitle.isForced
            tracks.append(track)
        }
        try write(tracks, duration: Double(seconds), indexed: indexed, to: url)
    }

    /// A track of silence in `codecID`: AAC or Opus as AudioToolbox encodes them, or DTS with no
    /// packets, which has no first frame to read a layout from and so stays a sound that cannot play
    /// (DTS with frames plays: `QuickViewDTSTests`).
    nonisolated private static func soundTrack(
        _ codecID: String,
        number: UInt64,
        seconds: Int
    ) throws -> Track {
        guard codecID != "A_DTS" else {
            return Track(
                number: number,
                isVideo: false,
                codecID: codecID,
                codecPrivate: nil,
                packets: []
            )
        }
        let isOpus = codecID == "A_OPUS"
        let encoded = try encode(
            isOpus ? kAudioFormatOpus : kAudioFormatMPEG4AAC,
            seconds: Double(seconds),
            amplitude: 0,
            framesPerPacket: isOpus ? 960 : 0
        )
        // OpusHead: version 1, two channels, no pre-skip, 48 kHz, no gain, mapping family 0.
        let opusHead = Data("OpusHead".utf8) + Data([1, 2, 0, 0, 0x80, 0xBB, 0, 0, 0, 0, 0])
        return Track(
            number: number,
            isVideo: false,
            codecID: codecID,
            codecPrivate: isOpus ? opusHead : try audioSpecificConfig(fromCookie: encoded.cookie),
            packets: encoded.packets
        )
    }
}
