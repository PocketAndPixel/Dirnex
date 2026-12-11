import Foundation

/// The subtitle lines on screen at a seek's target, found in the file's index and read from where it
/// says they are (PLAN.md §M45 ▸ Slice 5).
///
/// A seek reads from the key picture before its target, so a line that began before that picture is
/// never met on the way, and nothing shows until the next one. mkvmerge and FFmpeg index every subtitle
/// block with its place in its cluster and how long it lasts: all 317 057 text blocks of the 137 files
/// on this Mac whose index names them. So the index alone says which lines are still showing, and each
/// is one small read away.
extension MatroskaFile {
    /// How many of a track's positions are looked at, back from the last at or before a target. Two
    /// lines of one track overlapped 7 times in 302 061 on this Mac, and three never did.
    static let showingLookBack = 8

    /// How much one read of an indexed block fetches: a cluster's head, or a subtitle block whole.
    static let indexedBlockWindow = 4 * 1024

    /// The positions of `track` whose blocks may be showing at `ticks`, earliest first: among the
    /// track's last `showingLookBack` positions at or before it, each the index says lasts past it, and
    /// the last one when the index does not say how long it lasts, which only its block can then say.
    static func positions(
        showingAt ticks: Int64,
        track: UInt64,
        in cues: [MatroskaCuePoint]
    ) -> [(time: UInt64, position: MatroskaCuePoint.Position)] {
        guard ticks >= 0 else { return [] }
        let target = UInt64(ticks)
        var found: [(time: UInt64, position: MatroskaCuePoint.Position)] = []
        var seen = 0
        for cue in cues[..<count(atOrBefore: target, in: cues)].reversed() {
            for position in cue.positions where position.track == track {
                seen += 1
                if let duration = position.duration {
                    let (end, overflow) = cue.time.addingReportingOverflow(duration)
                    if overflow || end > target { found.append((cue.time, position)) }
                } else if seen == 1 {
                    found.append((cue.time, position))
                }
            }
            if seen >= showingLookBack { break }
        }
        return found.reversed()
    }
}

/// Reads the blocks an index names for one seek, through one window, reading each cluster's head once
/// (PLAN.md §M45 ▸ Slice 5).
///
/// The lines of several tracks that show at once lie side by side in one cluster, so read in the
/// file's order they cost the cluster's head and one window of its blocks. Over 437 seeks across an
/// episode with four text tracks, a reader for each line made two reads for each of the 162 lines it
/// brought, 324 in all, which over a share is a round trip each.
struct MatroskaIndexedBlockReader {
    let file: MatroskaFile
    private var reader: EBMLReader
    /// Each cluster looked at, by where it starts, or `nil` for one whose head could not be read.
    private var heads: [UInt64: Head?] = [:]

    /// Where a cluster's data starts and ends, and its time.
    private struct Head {
        let dataOffset: UInt64
        let limit: UInt64
        let time: UInt64
    }

    init(file: MatroskaFile) {
        self.file = file
        reader = EBMLReader(source: file.source, windowSize: MatroskaFile.indexedBlockWindow)
    }

    /// The block `position` names, read from its place in its cluster (`CueRelativePosition`), with its
    /// frames as the decoder wants them; `nil` when the index gives no place, or the place holds no
    /// block of the position's track.
    ///
    /// libmatroska 1.4.0's mkvmerge points at the `Block` inside a `BlockGroup` rather than at the
    /// group, in 8 files on this Mac, so the group's `BlockDuration` is out of reach there and the
    /// index's duration stands in, as it does for a simple block.
    mutating func block(at position: MatroskaCuePoint.Position) throws -> (
        block: MatroskaBlock,
        frames: [Data]
    )? {
        guard let relative = position.relativePosition,
              let head = try head(at: position.clusterOffset)
        else { return nil }
        let (offset, overflow) = head.dataOffset.addingReportingOverflow(relative)
        guard !overflow, offset < head.limit,
              let element = try reader.element(at: offset), let end = element.end, end <= head.limit
        else { return nil }
        guard end - offset <= UInt64(MatroskaFile.loadedClusterLimit) else {
            throw MatroskaError.tooLarge(offset: offset)
        }
        var read: MatroskaClusterReader.RelativeBlock
        switch element.id {
        case 0xA0:
            read = try MatroskaClusterReader.readBlockGroup(element, with: &reader)
        case 0xA3:
            read = try MatroskaClusterReader.readBlock(element, isSimple: true, with: &reader)
        case 0xA1:
            read = try MatroskaClusterReader.readBlock(element, isSimple: false, with: &reader)
            // Its group's references are out of reach, and a subtitle has none.
            read.isKeyframe = true
        default:
            return nil
        }
        guard read.track == position.track else { return nil }
        if read.duration == nil { read.duration = position.duration }
        let block = read.block(at: Int64(clamping: head.time))
        let encoding = try file.frameEncoding(of: block)
        let frames = try block.frames.map { range in
            let count = Int(range.upperBound - range.lowerBound)
            let stored = Data(try reader.bytes(at: range.lowerBound, count: count))
            guard stored.count == count else { throw MatroskaError.truncated }
            if case let .headerStripping(prefix) = encoding { return prefix + stored }
            return stored
        }
        return (block, frames)
    }

    /// The cluster starting at `offset`, read the first time it is asked for. Its time is its
    /// `Timestamp`, which muxers write first; a cluster with none before its first block has no head
    /// here, though the cluster reader takes a later one.
    private mutating func head(at offset: UInt64) throws -> Head? {
        if let known = heads[offset] { return known }
        var head: Head?
        if let cluster = try reader.element(at: offset), cluster.id == MatroskaHead.cluster {
            let limit = min(cluster.end ?? file.segmentEnd, file.segmentEnd)
            var at = cluster.dataOffset
            while head == nil, at < limit, let child = try reader.element(at: at), let end = child.end {
                if child.id == 0xA0 || child.id == 0xA3 { break }
                if child.id == 0xE7 {
                    head = Head(
                        dataOffset: cluster.dataOffset,
                        limit: limit,
                        time: try reader.unsigned(child) ?? 0
                    )
                }
                at = end
            }
        }
        heads[offset] = .some(head)
        return head
    }
}
