import AVFoundation
import DirnexCore

/// The sounds of a file AVFoundation plays that are one another's alternatives, one playing at a time,
/// and how one is made to play (PLAN.md §M42 ▸ Sound tracks, §M45 ▸ Slice 6).
///
/// **The file says which are alternatives, or its languages do.** Probed 2026-11-21 over MP4s written
/// with and without an `AVAssetWriterInputGroup`: tracks sharing an alternate group come back as an
/// audible `AVMediaSelectionGroup`, one track enabled, and AVPlayer plays the one selected. FFmpeg puts
/// every sound of a file in one group, and so does everything built on it.
///
/// Tracks in no group are all enabled and AVPlayer plays them together, as QuickTime Player does, which
/// is what a recording with a microphone on a track of its own means. Four films on Oleg's share are
/// written that way too, and each played its seven to nine dubs over one another. So sounds in no group
/// that name two languages or more are taken for alternatives (`MediaSoundChoice.areLanguages`), and
/// the rest are left to play as the file says.
struct QuickViewAudibleOptions {
    /// What a sound is picked in.
    enum Choosing {
        /// The file's group of alternatives, each sound's `id` its place there.
        case group(AVMediaSelectionGroup)
        /// The item's own tracks, each sound's `id` its track's: the one playing is enabled and the
        /// others are not.
        case tracks
    }

    let choosing: Choosing
    /// In the file's order.
    let sounds: [QuickViewSoundTrack]

    /// Make `id`, one of `sounds`, the sound `item` plays, before the item goes up, while it plays or while
    /// it is paused: the clock keeps its place (probed 2026-12-12).
    @MainActor
    func play(_ id: UInt64, in item: AVPlayerItem) {
        switch choosing {
        case let .group(group):
            guard let place = Int(exactly: id), group.options.indices.contains(place) else { return }
            item.select(group.options[place], in: group)
        case .tracks:
            for (track, sound) in Self.audioTracks(of: item) {
                track.isEnabled = sound == id
            }
        }
    }

    /// The sound `item` plays, or `nil` for none of these.
    @MainActor
    func playing(in item: AVPlayerItem) -> UInt64? {
        switch choosing {
        case let .group(group):
            item.currentMediaSelection.selectedMediaOption(in: group)
                .flatMap { group.options.firstIndex(of: $0) }
                .map(UInt64.init)
        case .tracks:
            Self.audioTracks(of: item).first { $0.track.isEnabled }?.id
        }
    }

    /// `item`'s sounds with their tracks' IDs. They are there as soon as the item is made from an asset
    /// that has loaded its tracks, and the flags set on them then hold as it goes up (probed 2026-12-12).
    @MainActor
    private static func audioTracks(of item: AVPlayerItem) -> [
        (track: AVPlayerItemTrack, id: UInt64)
    ] {
        item.tracks.compactMap { track in
            guard let asset = track.assetTrack, asset.mediaType == .audio else { return nil }
            return (track, UInt64(asset.trackID))
        }
    }

    // MARK: - Reading them

    /// `asset`'s alternatives, or `nil` for a file with fewer than two. `file` is the core's reading of
    /// the same file, which has the tracks' names.
    @MainActor
    static func load(_ asset: AVURLAsset, names file: MP4File?) async -> QuickViewAudibleOptions? {
        guard let group = try? await asset.loadMediaSelectionGroup(for: .audible) else {
            return await ungrouped(asset, names: file)
        }
        guard group.options.count > 1 else { return nil }
        var sounds: [QuickViewSoundTrack] = []
        for (place, option) in group.options.enumerated() {
            let track = await track(of: option, in: asset)
            let name = track.flatMap { file?.name(of: $0) }
            sounds.append(QuickViewSoundTrack(
                id: UInt64(place),
                language: option.extendedLanguageTag ?? option.locale?.identifier,
                codec: option.mediaSubTypes.first.map {
                    MediaCodecName.name(for: FourCharCode(truncating: $0))
                } ?? "",
                channels: await track?.channelCount(in: file),
                name: name,
                isDecodable: option.isPlayable,
                isDefault: option == group.defaultOption,
                isSecondarySound: option.hasMediaCharacteristic(.isAuxiliaryContent)
                    || option.hasMediaCharacteristic(.describesVideoForAccessibility)
                    || MediaSoundChoice.namesCommentary(name)
            ))
        }
        return QuickViewAudibleOptions(choosing: .group(group), sounds: sounds)
    }

    /// The sounds of a file that puts them in no group, when they are its languages.
    @MainActor
    private static func ungrouped(
        _ asset: AVURLAsset,
        names file: MP4File?
    ) async -> QuickViewAudibleOptions? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), tracks.count > 1
        else { return nil }
        var sounds: [QuickViewSoundTrack] = []
        for track in tracks {
            guard let (isEnabled, isPlayable, characteristics, descriptions) = try? await track.load(
                .isEnabled,
                .isPlayable,
                .mediaCharacteristics,
                .formatDescriptions
            ) else { return nil }
            let name = file?.name(of: track)
            sounds.append(QuickViewSoundTrack(
                id: UInt64(track.trackID),
                language: await track.languageName,
                codec: descriptions.first.map {
                    MediaCodecName.name(for: CMFormatDescriptionGetMediaSubType($0))
                } ?? "",
                channels: await track.channelCount(in: file),
                name: name,
                isDecodable: isPlayable,
                isDefault: isEnabled,
                isSecondarySound: characteristics.contains(.isAuxiliaryContent)
                    || characteristics.contains(.describesVideoForAccessibility)
                    || MediaSoundChoice.namesCommentary(name)
            ))
        }
        guard MediaSoundChoice.areLanguages(sounds) else { return nil }
        return QuickViewAudibleOptions(choosing: .tracks, sounds: sounds)
    }

    /// The track `option` plays, for what the option does not say: its channels, and its name by way of
    /// its ID.
    @MainActor
    private static func track(
        of option: AVMediaSelectionOption,
        in asset: AVURLAsset
    ) async -> AVAssetTrack? {
        guard let id = option.trackID else { return nil }
        return try? await asset.loadTrack(withTrackID: id)
    }
}

extension AVMediaSelectionOption {
    /// The ID of the track it plays. An option names no track in public, and its property list does
    /// (`MediaSelectionOptionsPersistentID`, probed 2026-11-21), so without that key there is none.
    var trackID: CMPersistentTrackID? {
        let properties = propertyList() as? [String: Any]
        return (properties?["MediaSelectionOptionsPersistentID"] as? NSNumber)?.int32Value
    }
}

extension AVAssetTrack {
    /// The language it names: a BCP 47 tag, or an ISO 639-2 code.
    @MainActor var languageName: String? {
        get async {
            guard let (tag, code) = try? await load(.extendedLanguageTag, .languageCode) else { return nil }
            return tag ?? code
        }
    }

    /// How many channels a sound has: as `file`, the core's reading of the same file, counts more than
    /// two, and else as AVFoundation does.
    @MainActor
    func channelCount(in file: MP4File?) async -> Int? {
        if let counted = file?.track(id: UInt32(trackID))?.channels { return counted }
        return (try? await load(.formatDescriptions))?.first
            .flatMap { CMAudioFormatDescriptionGetStreamBasicDescription($0)?.pointee.mChannelsPerFrame }
            .map(Int.init)
    }
}

extension MP4File {
    /// The name the file gives `track`, its own or its handler's, which AVFoundation does not read.
    func name(of track: AVAssetTrack) -> String? {
        self.track(id: UInt32(track.trackID))?.name
    }

    /// `asset`'s file as the core reads it, for what AVFoundation leaves out: its tracks' names, and its
    /// subtitles' lines (PLAN.md §M45 ▸ Slices 6 and 7). `nil` for a file with one sound and no text,
    /// which is most of them and is not read a second time, and for one that is no MP4 or MOV.
    @MainActor
    static func load(_ asset: AVURLAsset) async -> MP4File? {
        guard let tracks = try? await asset.load(.tracks),
              tracks.count(where: { $0.mediaType == .audio }) > 1
              || tracks.contains(where: { $0.mediaType == .text || $0.mediaType == .subtitle })
        else { return nil }
        let url = asset.url
        return await BlockingWork.run {
            guard let source = try? FileByteSource(url: url) else { return nil }
            return try? MP4File(source: source)
        }
    }
}
