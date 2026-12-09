import DirnexCore

/// ASF in the core's player (PLAN.md §M44 ▸ Slice 1): a `.wmv`, `.wma` or `.asf` holding streams this
/// Mac decodes, such as MPEG-4 Part 2 and MP3. Windows Media Video and Audio keep the card until the core
/// decodes them (Slices 2 to 4).
extension SampleBufferPreparation {
    /// `file` ready to play, with the sound in `language` where it has one that decodes, or `nil` when
    /// it holds nothing this Mac decodes. Reads each picture and sound stream's first object from the
    /// file's first packets, as an AVI's first chunk is read: an H.264 picture's parameter sets, an MP3
    /// frame's header.
    static func prepare(_ file: ASFFile, language: String?) -> SampleBufferPreparation? {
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
        let plan = ASFPlaybackPlan(tracks: file.streams, language: language) { stream in
            formats[UInt64(stream.number)].map(MediaSampleBridge.canDecode) == true
        }
        guard plan.isPlayable else { return nil }
        let picture = plan.video
        let demuxer: @Sendable (ASFStream?) -> any MediaDemuxing = { sound in
            decoding(
                ASFDemuxer(
                    file: file,
                    streams: [picture, sound].compactMap(\.self),
                    formats: soundFormats
                ),
                decoded
            )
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
