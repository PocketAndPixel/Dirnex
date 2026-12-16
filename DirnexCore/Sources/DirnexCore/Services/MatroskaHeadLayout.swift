import Foundation

/// A Matroska segment's head, the level-one elements before the first cluster, laid out again around an
/// edit (PLAN.md §M46 ▸ Slice 4).
///
/// **Everything in the head can move but the clusters' neighbours' positions.** Probed 2026-12-16 over
/// 542 files: the head holds `SeekHead`, `Void`, `Info`, `Tracks` and sometimes `Chapters`,
/// `Attachments` or (from Lavf) `Tags`, and nothing records where any of them lies but a `SeekHead`.
/// Cues name clusters alone, and every file keeps them after the clusters. So an element that grows can
/// push the ones after it into the `Void`s further on, or pull everything back into a `Void` before it,
/// as long as the `SeekHead` is written again with the new positions.
///
/// - **mkvmerge** (524 files) leaves a `Void` after `Tracks` of 652 bytes at the least and 1 369 at the
///   median, and one of about 4 KB after the `SeekHead`, before `Info`.
/// - **Lavf** (17) writes `Tags` straight after `Tracks`, so its only room is the `Void` after the
///   `SeekHead`, and a longer title pulls `SeekHead`, `Info` and `Tracks` back into it.
///
/// An element too large to hold in the undo journal (`movableLimit`, a font attachment) stays where it
/// is, and divides the head into runs that are laid out one by one.
struct MatroskaHeadLayout {
    struct Item {
        let id: UInt32
        /// Where it starts in the file, and its length with its header, as the file has it.
        let offset: UInt64
        let length: UInt64
        /// Its bytes as the edit leaves them, for an element that may move; `nil` for a `Void`, which is
        /// room, and for an element too large to move.
        var base: [UInt8]?
        /// How many bytes wider its size field is written than `base` has it, to take up a gap of one
        /// byte, which no `Void` can fill.
        var widening = 0

        var isVoid: Bool { id == EBMLEncoding.voidID }
        var isFixed: Bool { !isVoid && base == nil }

        var bytes: [UInt8]? {
            guard var bytes = base else { return nil }
            for _ in 0..<widening {
                bytes = EBMLEncoding.widened(bytes) ?? bytes
            }
            return bytes
        }
    }

    /// A stretch of the head between two elements that do not move, or its ends.
    struct Run {
        let start: UInt64
        let end: UInt64
        /// The items in it that move, in order; the rest of it is room.
        let items: [Int]
    }

    static let seekHeadID: UInt32 = 0x114D9B74
    static let seekID: UInt32 = 0x4DBB
    static let seekIDID: UInt32 = 0x53AB
    static let seekPositionID: UInt32 = 0x53AC

    /// The largest element that moves. A film's head elements are a few kilobytes; an attachment of
    /// fonts is megabytes, and the undo journal holds every byte an edit in place writes over.
    static let movableLimit: UInt64 = 64 * 1024

    let segmentDataOffset: UInt64
    let start: UInt64
    let end: UInt64
    var items: [Item]
    /// Each `SeekHead` of the head as the file has it, by item, which a layout writes again from.
    let seekHeads: [Int: EBMLNode]
    /// `SeekHead`s past the head (mkvmerge 3.4 wrote a second one at the end), with where they lie.
    let outsideSeekHeads: [OutsideSeekHead]

    /// A `SeekHead` past the head, where it lies and how long it is.
    struct OutsideSeekHead {
        let offset: UInt64
        let length: Int
        let node: EBMLNode
    }

    // MARK: - Reading

    /// Reads the head of `file`.
    static func read(_ file: MatroskaFile) throws -> MatroskaHeadLayout {
        var reader = EBMLReader(source: file.source)
        let start = file.segmentDataOffset
        let end = file.firstClusterOffset ?? file.segmentEnd
        var items: [Item] = []
        var seekHeads: [Int: EBMLNode] = [:]
        var offset = start
        while offset < end {
            guard let element = try reader.element(at: offset) else { throw MatroskaEditRefusal.malformed }
            guard let elementEnd = element.end else { throw MatroskaEditRefusal.unknownSize }
            guard elementEnd <= end else { throw MatroskaEditRefusal.malformed }
            let length = elementEnd - offset
            var item = Item(id: element.id, offset: offset, length: length)
            let isHeadElement = [seekHeadID, MatroskaHeadEdit.infoID, MatroskaHeadEdit.tracksID]
                .contains(element.id)
            if !item.isVoid, isHeadElement || length <= movableLimit {
                guard length <= UInt64(MatroskaFile.headElementLimit) else {
                    throw MatroskaError.tooLarge(offset: offset)
                }
                item.base = try [UInt8](file.source.read(at: offset, count: Int(length)))
            }
            if element.id == seekHeadID {
                seekHeads[items.count] = try EBMLNode.read(
                    element,
                    opening: [seekHeadID, seekID],
                    with: &reader
                )
            }
            items.append(item)
            offset = elementEnd
        }
        return try MatroskaHeadLayout(
            segmentDataOffset: start,
            start: start,
            end: end,
            items: items,
            seekHeads: seekHeads,
            outsideSeekHeads: readOutsideSeekHeads(seekHeads.values, file: file, headEnd: end)
        )
    }

    /// The `SeekHead`s the head's `SeekHead`s name past the head, and those they name in turn.
    private static func readOutsideSeekHeads(
        _ heads: some Collection<EBMLNode>,
        file: MatroskaFile,
        headEnd: UInt64
    ) throws -> [OutsideSeekHead] {
        var reader = EBMLReader(source: file.source)
        var found: [OutsideSeekHead] = []
        var pending = heads.flatMap { seekEntries($0, segmentDataOffset: file.segmentDataOffset) }
            .filter { $0.id == seekHeadID }.map(\.position)
        var visited: Set<UInt64> = []
        while let position = pending.popLast() {
            guard position >= headEnd, visited.insert(position).inserted,
                  let element = try? reader.element(at: position), element.id == seekHeadID,
                  let end = element.end, end <= file.source.length,
                  end - position <= UInt64(MatroskaFile.headElementLimit)
            else { continue }
            let node = try EBMLNode.read(element, opening: [seekHeadID, seekID], with: &reader)
            found.append(OutsideSeekHead(offset: position, length: Int(end - position), node: node))
            pending += seekEntries(node, segmentDataOffset: file.segmentDataOffset)
                .filter { $0.id == seekHeadID }.map(\.position)
        }
        return found.sorted { $0.offset < $1.offset }
    }

    /// The `(ID, absolute position)` of each entry of `seekHead`.
    static func seekEntries(_ seekHead: EBMLNode, segmentDataOffset: UInt64) -> [
        (id: UInt32, position: UInt64)
    ] {
        seekHead.children.compactMap { seek in
            guard seek.id == seekID, let idBytes = seek.childData(seekIDID), idBytes.count <= 4,
                  let position = seek.unsigned(seekPositionID)
            else { return nil }
            let id = idBytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let (absolute, overflow) = segmentDataOffset.addingReportingOverflow(position)
            return overflow ? nil : (id, absolute)
        }
    }

    /// `seekHead` with each entry's position moved by `move`, which takes an element's ID and where it
    /// lies now and answers where it will lie. Each position keeps the width it had where it still fits.
    static func moved(
        _ seekHead: EBMLNode,
        oldSegmentDataOffset: UInt64,
        newSegmentDataOffset: UInt64,
        _ move: (UInt32, UInt64) -> UInt64
    ) -> EBMLNode {
        var node = seekHead
        node.updateChildren(seekID) { seek in
            guard let idBytes = seek.childData(seekIDID), idBytes.count <= 4,
                  let position = seek.unsigned(seekPositionID)
            else { return }
            let id = idBytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            let moved = move(id, oldSegmentDataOffset + position) - newSegmentDataOffset
            seek.updateChildren(seekPositionID) { field in
                field.payload = .data(EBMLEncoding.unsignedData(moved, width: field.data.count))
            }
        }
        return node
    }

    // MARK: - The items an edit changes

    func index(of id: UInt32) -> Int? {
        items.firstIndex { $0.id == id }
    }

    /// The item at `index` read as a node, opening the masters in `opening`.
    func node(at index: Int, opening: Set<UInt32>) throws -> EBMLNode {
        guard let bytes = items[index].base else { throw MatroskaEditRefusal.malformed }
        var reader = EBMLReader(source: DataByteSource(Data(bytes)))
        guard let element = try reader.element(at: 0) else { throw MatroskaEditRefusal.malformed }
        return try EBMLNode.read(element, opening: opening, with: &reader)
    }

    // MARK: - Laying out in place

    /// The head's runs: the stretches between elements that do not move.
    var runs: [Run] {
        var runs: [Run] = []
        var runStart = start
        var members: [Int] = []
        for (index, item) in items.enumerated() {
            if item.isFixed {
                runs.append(Run(start: runStart, end: item.offset, items: members))
                runStart = item.offset + item.length
                members = []
            } else if !item.isVoid {
                members.append(index)
            }
        }
        runs.append(Run(start: runStart, end: end, items: members))
        return runs
    }

    /// Where each moving item starts once the head is laid out in place, by item; `nil` when the edit
    /// does not fit. Each `SeekHead` of the head is written again for the positions, which can change
    /// its own length, so the layout is repeated until it holds.
    mutating func layOutInPlace() -> [Int: UInt64]? {
        for _ in 0..<8 {
            var placements: [Int: UInt64] = [:]
            for run in runs {
                guard let placed = place(run) else { return nil }
                placements.merge(placed) { first, _ in first }
            }
            var settled = true
            for (index, seekHead) in seekHeads {
                let moved = Self.moved(
                    seekHead,
                    oldSegmentDataOffset: segmentDataOffset,
                    newSegmentDataOffset: segmentDataOffset
                ) { id, position in newPosition(of: id, at: position, placements: placements) }
                if moved.encoded != items[index].base {
                    items[index].base = moved.encoded
                    settled = false
                }
            }
            if settled { return placements }
        }
        return nil
    }

    /// Where the element with `id` that lies at `position` lies after the layout: its new place if it
    /// moved, else where it was.
    func newPosition(of id: UInt32, at position: UInt64, placements: [Int: UInt64]) -> UInt64 {
        guard let index = items.firstIndex(where: { $0.offset == position && $0.id == id }) else {
            return position
        }
        return placements[index] ?? position
    }

    /// Places the run's items: first each where it was, pushing those after it on where one grew, then
    /// all of them packed from the run's start. A gap of one byte at the end is taken up by writing an
    /// item's size one byte wider.
    private mutating func place(_ run: Run) -> [Int: UInt64]? {
        for packed in [false, true] {
            for _ in 0..<(run.items.count + 1) {
                let (placements, cursor) = placements(of: run, packed: packed)
                if cursor <= run.end {
                    let gap = run.end - cursor
                    if gap != 1 { return placements }
                    // Widen the last item that can be widened, and try again.
                    guard let last = run.items.last(where: { index in
                        items[index].bytes.map { EBMLEncoding.widened($0) != nil } ?? false
                    }) else { break }
                    items[last].widening += 1
                } else {
                    break
                }
            }
            for index in run.items {
                items[index].widening = 0
            }
        }
        return nil
    }

    private func placements(of run: Run, packed: Bool) -> (placements: [Int: UInt64], cursor: UInt64) {
        var placements: [Int: UInt64] = [:]
        var cursor = run.start
        for index in run.items {
            let item = items[index]
            let length = UInt64(item.bytes?.count ?? 0)
            let gap = item.offset >= cursor ? item.offset - cursor : 0
            let place = !packed && item.offset >= cursor && gap != 1 ? item.offset : cursor
            placements[index] = place
            cursor = place + length
        }
        return (placements, cursor)
    }
}

// MARK: - The bytes

extension MatroskaHeadLayout {
    /// The patches that write the layout into the file, read from `source`: each run as laid out, with
    /// the room between items as `Void`s, compared with what the file holds, and each `SeekHead` past the
    /// head written again in place. `nil` when a `SeekHead` past the head would change its length.
    func patches(placements: [Int: UInt64], source: any RandomAccessByteSource) throws -> [FilePatch]? {
        var patches: [FilePatch] = []
        for run in runs where run.end > run.start {
            let old = try [UInt8](source.read(at: run.start, count: Int(run.end - run.start)))
            guard old.count == Int(run.end - run.start) else { throw MatroskaError.truncated }
            let new = try image(of: run, placements: placements, old: old)
            patches += FilePatch.differences(between: old, and: new, at: run.start)
        }
        for outside in outsideSeekHeads {
            let moved = Self.moved(
                outside.node,
                oldSegmentDataOffset: segmentDataOffset,
                newSegmentDataOffset: segmentDataOffset
            ) { id, position in newPosition(of: id, at: position, placements: placements) }
            let bytes = moved.encoded
            guard bytes.count == outside.length else { return nil }
            let old = try [UInt8](source.read(at: outside.offset, count: outside.length))
            patches += FilePatch.differences(between: old, and: bytes, at: outside.offset)
        }
        return patches
    }

    /// The run's bytes as laid out: each item at its place, and a `Void` in each gap.
    private func image(of run: Run, placements: [Int: UInt64], old: [UInt8]) throws -> [UInt8] {
        var image = old
        var cursor = run.start
        for index in run.items {
            guard let place = placements[index], let bytes = items[index].bytes else {
                throw MatroskaEditRefusal.malformed
            }
            try fill(&image, from: cursor, to: place, runStart: run.start)
            image.replaceSubrange(
                Int(place - run.start)..<Int(place - run.start) + bytes.count,
                with: bytes
            )
            cursor = place + UInt64(bytes.count)
        }
        try fill(&image, from: cursor, to: run.end, runStart: run.start)
        return image
    }

    /// Writes a `Void` over the gap from `from` to `to`, unless the file's own `Void`s fill it exactly
    /// already: a muxer may write a `Void`'s size wider than it needs, and writing it again would be a
    /// change of bytes that changes nothing.
    private func fill(_ image: inout [UInt8], from: UInt64, to: UInt64, runStart: UInt64) throws {
        guard to > from, !isFilledByVoids(from: from, to: to) else { return }
        guard let void = EBMLEncoding.void(length: Int(to - from)) else { throw MatroskaEditRefusal.malformed }
        image.replaceSubrange(Int(from - runStart)..<Int(to - runStart), with: void)
    }

    private func isFilledByVoids(from: UInt64, to: UInt64) -> Bool {
        var position = from
        while position < to {
            guard let void = items.first(where: { $0.isVoid && $0.offset == position }) else { return false }
            position += void.length
        }
        return position == to
    }
}
