import Foundation

/// The song a save of its tags reads and plans for (PLAN.md §M46 ▸ Slice 6), in its form: a FLAC file, an
/// MP3, an MP4.
extension SoundMetadataSave {
    /// The file as read before the edit, in its form. An MP3's tags and encoder line come with it, read
    /// before the write: `MPEGAudioFile` reads its ID3 tag from the file each time it is asked, and once
    /// written the file holds the new one.
    enum Song {
        case flac(FLACFile)
        case mpegAudio(MPEGAudioFile, tags: MediaTags, encoderSettings: String?)
        case mpeg4(MP4File)

        /// The song in `source`, told by its first bytes as Get Info tells it (`MediaDetails(source:)`).
        init(source: any RandomAccessByteSource) throws {
            let prefix = try source.read(at: 0, count: MediaContainer.sniffLength)
            var container = MediaContainer.sniff(prefix)
            if container == nil, let tag = try ID3v2Tag.length(at: 0, in: source) {
                container = try source.read(at: tag, count: 4) == Data("fLaC".utf8) ? .flac : nil
            }
            switch container {
            case .flac: self = try .flac(FLACFile(source: source))
            case .mpeg4: self = try .mpeg4(MP4File(source: source))
            case nil:
                let file = try MPEGAudioFile(source: source)
                self = .mpegAudio(
                    file,
                    tags: (try? file.tags()) ?? MediaTags(),
                    encoderSettings: try? file.encoderSettings()
                )
            default: throw MediaDetailsError.unreadable(container)
            }
        }

        var tags: MediaTags {
            switch self {
            case let .flac(file): file.tags
            case let .mpegAudio(_, tags, _): tags
            case let .mpeg4(file): file.tags
            }
        }

        func plan(
            _ edited: SoundMetadata,
            cover: SoundCoverEdit? = nil,
            source: any RandomAccessByteSource
        ) throws -> (plan: SoundTagPlan, chunkOffsets: [UInt64]?)? {
            switch self {
            case let .flac(file):
                try FLACMetadataWrite.plan(edited, cover: cover, file: file, source: source).map { (
                    $0,
                    nil
                ) }
            case let .mpegAudio(file, tags, _):
                try MPEGAudioMetadataWrite.plan(
                    edited,
                    cover: cover,
                    file: file,
                    tags: tags,
                    source: source
                ).map { ($0, nil) }
            case let .mpeg4(file):
                try MP4MetadataWrite.plan(edited, cover: cover, file: file, source: source).map { (
                    $0.plan,
                    $0.chunkOffsets
                ) }
            }
        }

        /// Whether the file in `source`, once written, reads as this song with the plan's tags.
        func readsAsPlanned(
            _ plan: SoundTagPlan,
            chunkOffsets: [UInt64]?,
            source: any RandomAccessByteSource
        ) -> Bool {
            switch self {
            case let .flac(original):
                guard let reread = try? FLACFile(source: source) else { return false }
                return FLACMetadataWrite.readsAsPlanned(reread, original: original, plan: plan)
            case let .mpegAudio(original, tags, encoderSettings):
                guard let reread = try? MPEGAudioFile(source: source) else { return false }
                return (try? MPEGAudioMetadataWrite.readsAsPlanned(
                    reread,
                    original: original,
                    tags: tags,
                    encoderSettings: encoderSettings,
                    plan: plan
                )) == true
            case let .mpeg4(original):
                guard let reread = try? MP4File(source: source), let chunkOffsets else { return false }
                return (try? MP4MetadataWrite.readsAsPlanned(
                    reread,
                    original: original,
                    plan: plan,
                    chunkOffsets: chunkOffsets,
                    source: source
                )) == true
            }
        }
    }
}
