import DirnexCore

/// ASF in the core's player (PLAN.md §M44 ▸ Slice 1): a `.wmv`, `.wma` or `.asf` holding streams this
/// Mac decodes, such as MPEG-4 Part 2 and MP3, or WMA versions 1 and 2 (Slice 2), WMV3 (Slice 4) and
/// MS-MPEG-4 v3 (§M45 ▸ Slice 2), which the core decodes. Other Windows Media Video, and WMV3 with a
/// tool the core does not decode, keep the card.
extension SampleBufferPreparation {
    /// `file` ready to play, with the sound last picked (`picks`) or one in `language`, the app's, where it
    /// has one that decodes, or `nil` when it holds nothing this Mac decodes. Reads each picture and sound
    /// stream's first object from the file's first packets, as an AVI's first chunk is read: an H.264
    /// picture's parameter sets, an MP3 frame's header.
    static func prepare(
        _ file: ASFFile,
        picks: MediaTrackPicks = MediaTrackPicks(),
        language: String?
    ) -> SampleBufferPreparation? {
        let candidates = file.streams.filter { stream in
            stream.isEnabled && (stream.kind == .video || stream.kind == .audio)
        }
        let firstObjects = (try? ASFDemuxer.firstObjects(of: file, streams: candidates)) ?? [:]
        var formats: [UInt64: MediaSampleFormat] = [:]
        for stream in candidates {
            formats[UInt64(stream.number)] = stream.sampleFormat(
                firstFrame: firstObjects[stream.number]
            )
        }
        // Each sound's own format, DTS's before it becomes PCM, by which the demuxer cuts it into frames.
        let soundFormats = formats.reduce(into: [Int: MediaSampleFormat.Audio]()) { sounds, entry in
            if case let .audio(audio) = entry.value { sounds[Int(entry.key)] = audio }
        }
        let decoded = decodingDTS(&formats) { firstObjects[Int($0)] }
        let wma = decodingWMA(&formats, streams: candidates)
        let plan = ASFPlaybackPlan(
            tracks: file.streams,
            picked: picks.sound,
            language: language
        ) { stream in
            formats[UInt64(stream.number)].map(MediaSampleBridge.canDecode) == true
        }
        guard plan.isPlayable else { return nil }
        let picture = plan.video
        let demuxer: @Sendable (ASFStream?) -> any MediaDemuxing = { sound in
            let base = decoding(
                ASFDemuxer(
                    file: file,
                    streams: [picture, sound].compactMap(\.self),
                    formats: soundFormats
                ),
                decoded
            )
            return wma.isEmpty ? base : WMADecodingDemuxer(base, decoding: wma)
        }
        let audioTracks = decodableSounds(
            plan.audioTracks.map { (UInt64($0.track.number), $0.isDecodable) }
        ) { formats[$0] }
        return SampleBufferPreparation(
            video: picture.flatMap { track(UInt64($0.number), formats[UInt64($0.number)]) },
            audio: plan.audio.flatMap { audioTracks[UInt64($0.number)] },
            audioTracks: audioTracks,
            sounds: sounds(plan),
            statedDuration: file.durationSeconds,
            demuxer: demuxer(plan.audio),
            makeDemuxer: { number in demuxer(file.stream(number: Int(clamping: number))) }
        )
    }

    /// WMA versions 1 and 2, which no Mac decodes (PLAN.md §M44 ▸ Slice 2): each such stream in `streams`
    /// gets the format of the PCM the core decodes it to. A stream WMA's reader refuses, such as WMA Pro,
    /// is left without one, and so undecodable. Returns the streams' configurations by track, for
    /// `WMADecodingDemuxer`.
    static func decodingWMA(
        _ formats: inout [UInt64: MediaSampleFormat],
        streams: [ASFStream]
    ) -> [UInt64: WMAConfiguration] {
        var decoded: [UInt64: WMAConfiguration] = [:]
        for stream in streams where stream.kind == .audio && formats[UInt64(stream.number)] == nil {
            guard let configuration = try? WMAConfiguration(stream: stream) else { continue }
            decoded[UInt64(stream.number)] = configuration
            formats[UInt64(stream.number)] = .audio(.decodedWMA(configuration))
        }
        return decoded
    }

    /// An ASF file's sound streams as the menu and the tooltip name them: the language its extended
    /// stream properties give, and the codec its format tag names. ASF gives a stream no name of its own.
    static func sounds(_ plan: ASFPlaybackPlan) -> [QuickViewSoundTrack] {
        plan.audioTracks.map { entry in
            QuickViewSoundTrack(
                id: UInt64(entry.track.number),
                language: entry.track.language,
                codec: MediaCodecName.name(windowsAudioTag: entry.track.audio?.formatTag ?? 0),
                channels: entry.track.audio?.channels,
                name: nil,
                isDecodable: entry.isDecodable,
                isSecondarySound: false
            )
        }
    }
}
