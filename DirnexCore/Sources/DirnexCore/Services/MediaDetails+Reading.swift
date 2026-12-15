import Foundation

/// Why a file's details could not be read.
public enum MediaDetailsError: Error, Equatable, Sendable {
    /// A container no reader here describes: Ogg, RealMedia, MXF, Flash Video, or not a film at all.
    case unreadable(MediaContainer?)
}

extension MediaDetails {
    /// The containers Get Info's tab describes (PLAN.md §M46 ▸ Slice 1).
    public static let readableContainers: Set<MediaContainer> = [
        .matroska, .webM, .mpeg4, .quickTime, .avi, .asf
    ]

    /// Reads what `source` holds, from its first bytes to the reader of its container.
    ///
    /// Reads headers alone: a Matroska film's head and the statistics at its end, an MP4's `moov` with
    /// its text tracks' sample tables, an AVI's or an ASF's header. A statistics block that cannot be
    /// read costs the bit rates, not the details. Throws the container's own error for a damaged file,
    /// and `MediaDetailsError.unreadable` for one in no container read here.
    public init(source: any RandomAccessByteSource) throws {
        let prefix = try source.read(at: 0, count: MediaContainer.sniffLength)
        let container = MediaContainer.sniff(prefix)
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
        default:
            throw MediaDetailsError.unreadable(container)
        }
    }
}
