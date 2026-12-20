import Foundation

extension MediaDetails {
    /// What Get Info says of a FLAC file (PLAN.md §M46 ▸ Slice 2): its one sound, its length, and the
    /// library that wrote its comments, which is the encoder's.
    ///
    /// The sound's rate is its frames' alone, so a cover of megabytes does not raise it: ffprobe gives
    /// none for a FLAC stream, and the whole file's rate, which the tab shows beside it, counts the
    /// cover.
    public init(flac file: FLACFile) {
        let tags = file.tags
        self.init(
            container: .flac,
            duration: file.duration,
            title: tags.title,
            muxingApp: file.vendor
        )
        self.tags = tags
        var track = MediaTrackDetails(position: 1, kind: .audio, codec: "FLAC")
        track.bitRate = file.audioBitRate
        track.audio = AudioDetails(
            channels: file.channels,
            sampleRate: Double(file.sampleRate),
            bitDepth: file.bitsPerSample
        )
        tracks = [track]
    }

    /// What Get Info says of an MP3, an MP2 or an MP1 (PLAN.md §M46 ▸ Slice 2): its one sound, its
    /// length, its tags, the program the ID3v2 tag names (`TSSE`), and the encoder the first frame
    /// names (LAME's "LAME3.100").
    public init(mpegAudio file: MPEGAudioFile) throws {
        let tags = try file.tags()
        self.init(
            container: .mpegAudio,
            duration: file.duration,
            title: tags.title,
            writingApp: try file.encoderSettings(),
            muxingApp: file.encoder
        )
        self.tags = tags
        var track = MediaTrackDetails(
            position: 1,
            kind: .audio,
            codec: MediaCodecName.name(for: Self.layerCodes[file.layer] ?? Self.layerCodes[3] ?? 0)
        )
        track.bitRate = file.bitRate
        track.isVariableBitRate = file.isVariableBitRate
        track.audio = AudioDetails(channels: file.channels, sampleRate: Double(file.sampleRate))
        tracks = [track]
    }

    /// Core Audio's codes for MPEG audio's layers, `.mp1` to `.mp3`, which `MediaCodecName` names.
    private static let layerCodes: [Int: UInt32] = [1: 0x2E6D_7031, 2: 0x2E6D_7032, 3: 0x2E6D_7033]
}
