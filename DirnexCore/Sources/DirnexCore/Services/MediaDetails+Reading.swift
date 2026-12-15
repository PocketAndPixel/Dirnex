import Foundation

/// Why a file's details could not be read.
public enum MediaDetailsError: Error, Equatable, Sendable {
    /// A container no reader here describes: Ogg, RealMedia, MXF, Flash Video, or not a film at all.
    case unreadable(MediaContainer?)
}

extension MediaDetails {
    /// The containers Get Info's tab describes (PLAN.md §M46 ▸ Slices 1 and 2).
    public static let readableContainers: Set<MediaContainer> = [
        .matroska, .webM, .mpeg4, .quickTime, .avi, .asf, .flac, .mpegAudio
    ]

    /// Reads what `source` holds, from its first bytes to the reader of its container.
    ///
    /// Reads headers alone: a Matroska film's head and the statistics at its end, an MP4's `moov` with
    /// its text tracks' sample tables, an AVI's or an ASF's header, a FLAC file's metadata, an MP3's
    /// tags and first frames. A statistics block that cannot be read costs the bit rates, not the
    /// details. Throws the container's own error for a damaged file, and `MediaDetailsError.unreadable`
    /// for one in no container read here.
    ///
    /// A file with an ID3 tag in front is FLAC when `fLaC` follows the tag, and MPEG audio when frames
    /// do; one with neither the bytes of a container nor a tag is tried as MPEG audio last, whose first
    /// frames can follow a few bytes of anything.
    public init(source: any RandomAccessByteSource) throws {
        let prefix = try source.read(at: 0, count: MediaContainer.sniffLength)
        var container = MediaContainer.sniff(prefix)
        if container == nil, let tag = try ID3v2Tag.length(at: 0, in: source) {
            container = try source.read(at: tag, count: 4) == Data("fLaC".utf8) ? .flac : nil
        }
        switch container {
        case .matroska, .webM:
            let file = try MatroskaFile(source: source)
            self.init(matroska: file, statistics: (try? file.trackStatistics()) ?? [:])
        case .mpeg4, .quickTime:
            try self.init(mp4: MP4File(source: source), container: container ?? .mpeg4)
        case .avi:
            try self.init(avi: AVIFile(source: source))
        case .asf:
            try self.init(asf: ASFFile(source: source))
        case .flac:
            try self.init(flac: FLACFile(source: source))
        case nil:
            guard let file = try? MPEGAudioFile(source: source) else { throw MediaDetailsError.unreadable(
                nil
            ) }
            try self.init(mpegAudio: file)
        default:
            throw MediaDetailsError.unreadable(container)
        }
    }
}
