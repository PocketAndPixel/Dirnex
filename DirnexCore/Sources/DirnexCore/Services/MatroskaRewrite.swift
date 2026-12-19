import Foundation

/// A Matroska file written again whole, for an edit its head has no room for (PLAN.md §M46 ▸ Slice 4,
/// decided by Oleg 2026-12-16: Save asks first, and rewrites on a yes).
///
/// The head is laid out again with its elements in their order and its `Void`s as they were, and
/// `padding` more room after the later of `Info` and `Tracks`, so the next edit fits in place. Everything
/// after the head moves on by the head's growth, and the file records where some of it lies, so these
/// are written again:
///
/// - **the segment's size**;
/// - **every `SeekHead`**, the head's and any past it;
/// - **the cues**, whose `CueClusterPosition`s name clusters, and whose `CueCodecState`s (2 of 542 files
///   probed) name a place inside one.
///
/// Nothing else in a file names a position: chapters, tags and attachments refer by UID. A cluster can
/// carry its own `Position`, which none of the 542 did, so a file whose first cluster has one is
/// refused rather than written with every cluster's wrong.
///
/// The new file is described as pieces, bytes of its own and stretches copied from the old file, which
/// ``write(from:toFileAt:progress:)`` streams out.
public struct MatroskaRewrite: Equatable, Sendable {
    public enum Piece: Equatable, Sendable {
        case bytes(Data)
        case copy(offset: UInt64, length: UInt64)

        var length: UInt64 {
            switch self {
            case let .bytes(data): UInt64(data.count)
            case let .copy(_, length): length
            }
        }
    }

    public let pieces: [Piece]
    /// Where the first cluster starts in the new file, which reading it back checks.
    public let firstClusterOffset: UInt64

    /// How long the new file is.
    public var length: UInt64 {
        pieces.reduce(0) { $0 + $1.length }
    }

    static let cuePointID: UInt32 = 0xBB
    static let cueTrackPositionsID: UInt32 = 0xB7
    static let cueClusterPositionID: UInt32 = 0xF1
    static let cueCodecStateID: UInt32 = 0xEA
    static let clusterPositionID: UInt32 = 0xA7
    static let segmentID: UInt32 = 0x18538067

    /// The room left after `Info` and `Tracks`: three times the median mkvmerge leaves.
    static let padding = 4096

    // MARK: - Planning

    /// The rewrite of `file` that writes `layout`, a head whose `Info` and `Tracks` carry the edit.
    init(layout: MatroskaHeadLayout, file: MatroskaFile) throws {
        guard let firstCluster = file.firstClusterOffset else { throw MatroskaEditRefusal.noClusters }
        // Cues before the clusters would have to name clusters that move by their own growth. Every file
        // probed keeps them after.
        if let cues = file.cuesOffset, cues < firstCluster { throw MatroskaEditRefusal.unusualLayout }
        guard file.segmentEnd <= file.source.length,
              (file.segmentSize.map { file.segmentDataOffset + $0 } ?? file.source.length) <= file.source.length
        else { throw MatroskaEditRefusal.malformed }
        try Self.checkClusterPositions(file, at: firstCluster)
        var planner = try MatroskaRewritePlanner(
            layout: layout,
            file: file,
            firstCluster: firstCluster
        )
        try planner.settle()
        pieces = planner.pieces()
        firstClusterOffset = planner.newSegmentDataOffset + planner.newHeadLength
    }

    /// Refuses a file whose first cluster records its own position. A muxer writes every cluster alike.
    private static func checkClusterPositions(_ file: MatroskaFile, at offset: UInt64) throws {
        var reader = EBMLReader(source: file.source)
        guard let cluster = try reader.element(at: offset) else { throw MatroskaEditRefusal.noClusters }
        var child = cluster.dataOffset
        for _ in 0..<4 {
            guard child < cluster.end ?? file.source.length, let element = try reader.element(
                at: child
            )
            else { return }
            if element.id == clusterPositionID { throw MatroskaEditRefusal.clusterPositions }
            guard let end = element.end else { return }
            child = end
        }
    }

    // MARK: - Writing

    /// How much is copied at a time.
    static let chunkSize = 4 * 1024 * 1024

    /// Writes the new file to `destination`, which must not exist, reading the old one from `source`.
    /// `progress` hears the bytes written so far after each piece and chunk, and stops the write by
    /// answering `false`, which throws `CancellationError` and leaves the partly written file for the
    /// caller to remove.
    public func write(
        from source: any RandomAccessByteSource,
        toFileAt destination: String,
        progress: (UInt64) -> Bool = { _ in true }
    ) throws {
        let descriptor = open(destination, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        var written: UInt64 = 0
        func emit(_ data: Data) throws {
            let code = FilePatchWrite.writeAll(descriptor, data, written)
            guard code == 0 else { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            written += UInt64(data.count)
            guard progress(written) else { throw CancellationError() }
        }
        for piece in pieces {
            switch piece {
            case let .bytes(data):
                try emit(data)
            case let .copy(offset, length):
                var copied: UInt64 = 0
                while copied < length {
                    let count = Int(min(UInt64(Self.chunkSize), length - copied))
                    let data = try source.read(at: offset + copied, count: count)
                    guard data.count == count else { throw MatroskaError.truncated }
                    try emit(data)
                    copied += UInt64(count)
                }
            }
        }
        guard fsync(descriptor) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
