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

        /// The other tags as Get Info's table edits them (PLAN.md §M46 ▸ Slice 14), or `nil` where this does
        /// not write them: an ID3 tag in a shape the writer leaves alone, or an M4A that keeps some where a
        /// film does. `source` is the file the song was read from.
        func otherTags(source: any RandomAccessByteSource) -> SoundOtherTags? {
            let entries: [SoundTagEntry]?
            let form: SoundOtherTags.Form
            switch self {
            case let .flac(file):
                form = .vorbis
                entries = try? FLACMetadataWrite.tagEntries(file, source: source)
            case .mpegAudio:
                form = .id3
                entries = try? ID3v2TagEdit.tagEntries(in: source)
            case .mpeg4:
                form = .mpeg4
                entries = try? MP4MetadataWrite.tagEntries(in: source)
            }
            return entries.flatMap { SoundTagEditing.otherTags($0, form: form, original: tags) }
        }

        func plan(
            _ edited: SoundMetadata,
            cover: SoundCoverEdit? = nil,
            other: SoundOtherTags? = nil,
            source: any RandomAccessByteSource
        ) throws -> (plan: SoundTagPlan, chunkOffsets: [UInt64]?)? {
            switch self {
            case let .flac(file):
                try FLACMetadataWrite.plan(
                    edited,
                    cover: cover,
                    other: other,
                    file: file,
                    source: source
                ).map { ($0, nil) }
            case let .mpegAudio(file, tags, _):
                try MPEGAudioMetadataWrite.plan(
                    edited,
                    cover: cover,
                    other: other,
                    file: file,
                    tags: tags,
                    source: source
                ).map { ($0, nil) }
            case let .mpeg4(file):
                try MP4MetadataWrite.plan(
                    edited,
                    cover: cover,
                    other: other,
                    file: file,
                    source: source
                ).map { ($0.plan, $0.chunkOffsets) }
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
