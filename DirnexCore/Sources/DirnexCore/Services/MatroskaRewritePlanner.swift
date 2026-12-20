import Foundation

/// The arithmetic behind a ``MatroskaRewrite`` (PLAN.md §M46 ▸ Slice 4): where each element of the new
/// head goes, what the cues and every `SeekHead` say once the clusters have moved, and the new file as
/// pieces. It is settled by repeating it: a position written longer makes the cues or a `SeekHead`
/// longer, which moves what follows.
struct MatroskaRewritePlanner {
    /// One element of the new head: an item of the layout, or the `Void` of added room.
    struct HeadEntry {
        var item: Int?
        var length: UInt64
    }

    /// An element past the head written again, with where it lies and how long it was and will be.
    struct Replaced {
        let offset: UInt64
        let oldLength: UInt64
        let node: EBMLNode
        let isCues: Bool
        var bytes: [UInt8]
    }

    var layout: MatroskaHeadLayout
    let file: MatroskaFile
    let firstCluster: UInt64
    var entries: [HeadEntry] = []
    /// The entry of added room, which a `SeekHead` written longer or shorter takes from or gives to.
    var paddingEntry: Int
    var replaced: [Replaced] = []
    let oldHeadLength: UInt64
    let newHeadLength: UInt64
    var newSegmentSizeWidth: Int
    var newSegmentDataOffset: UInt64

    init(layout: MatroskaHeadLayout, file: MatroskaFile, firstCluster: UInt64) throws {
        self.layout = layout
        self.file = file
        self.firstCluster = firstCluster
        let anchor = [MatroskaHeadEdit.infoID, MatroskaHeadEdit.tracksID]
            .compactMap { layout.index(of: $0) }.max() ?? layout.items.count - 1
        var entries: [HeadEntry] = []
        var paddingEntry: Int?
        for (index, item) in layout.items.enumerated() {
            let length = item.isVoid || item.isFixed ? item.length : UInt64(
                item.bytes?.count ?? 0
            )
            entries.append(HeadEntry(item: index, length: length))
            if index == anchor {
                entries.append(HeadEntry(item: nil, length: UInt64(MatroskaRewrite.padding)))
                paddingEntry = entries.count - 1
            }
        }
        self.entries = entries
        self.paddingEntry = paddingEntry ?? entries.count - 1
        oldHeadLength = firstCluster - file.segmentDataOffset
        newHeadLength = entries.reduce(0) { $0 + $1.length }
        let width = Int(file.segmentDataOffset - file.segmentOffset) - 4
        newSegmentSizeWidth = width
        newSegmentDataOffset = file.segmentDataOffset
        replaced = try Self.replacedElements(
            file: file,
            layout: layout,
            firstCluster: firstCluster
        )
    }

    /// The cues and the `SeekHead`s past the head, in the order they lie.
    private static func replacedElements(
        file: MatroskaFile,
        layout: MatroskaHeadLayout,
        firstCluster: UInt64
    ) throws -> [Replaced] {
        var found: [Replaced] = layout.outsideSeekHeads.filter { $0.offset >= firstCluster }.map {
            Replaced(
                offset: $0.offset,
                oldLength: UInt64($0.length),
                node: $0.node,
                isCues: false,
                bytes: []
            )
        }
        if let cuesOffset = file.cuesOffset, cuesOffset >= firstCluster {
            var reader = EBMLReader(source: file.source)
            guard let element = try reader.element(at: cuesOffset), element.id == MatroskaHead.cues,
                  let end = element.end, end <= file.source.length
            else { throw MatroskaEditRefusal.malformed }
            guard end - cuesOffset <= UInt64(MatroskaFile.cuesLimit) else {
                throw MatroskaError.tooLarge(offset: cuesOffset)
            }
            let node = try EBMLNode.read(
                element,
                opening: [
                    MatroskaHead.cues,
                    MatroskaRewrite.cuePointID,
                    MatroskaRewrite.cueTrackPositionsID
                ],
                with: &reader
            )
            found.append(Replaced(
                offset: cuesOffset, oldLength: end - cuesOffset, node: node, isCues: true,
                bytes: []
            ))
        }
        return found.sorted { $0.offset < $1.offset }
    }

    /// How much longer the head is.
    var headGrowth: Int64 { Int64(newHeadLength) - Int64(oldHeadLength) }

    /// Where the head's entries start, relative to the segment's data.
    var entryPositions: [UInt64] {
        var positions: [UInt64] = []
        var position: UInt64 = 0
        for entry in entries {
            positions.append(position)
            position += entry.length
        }
        return positions
    }

    /// Where an element that lies at `old`, relative to the old segment's data, lies in the new file,
    /// relative to the new segment's data.
    func newRelative(of id: UInt32?, at old: UInt64, headPositions: [UInt64]) -> UInt64 {
        let absolute = file.segmentDataOffset + old
        if absolute < firstCluster {
            let match = entries.indices.first { entryIndex in
                guard let item = entries[entryIndex].item else { return false }
                let candidate = layout.items[item]
                return candidate.offset == absolute && (id == nil || candidate.id == id)
            }
            guard let match else { return old }
            return headPositions[match]
        }
        let growth = replaced.filter { $0.offset < absolute }
            .reduce(Int64(0)) { $0 + Int64($1.bytes.count) - Int64($1.oldLength) }
        return UInt64(Int64(old) + headGrowth + growth)
    }

    /// Writes every positioned element again until nothing it writes changes another's length.
    mutating func settle() throws {
        for replacedIndex in replaced.indices {
            replaced[replacedIndex].bytes = replaced[replacedIndex].node.encoded
        }
        for _ in 0..<8 {
            let positions = entryPositions
            var settled = true
            // The cues and the `SeekHead`s past the head.
            for replacedIndex in replaced.indices {
                let item = replaced[replacedIndex]
                let bytes = item.isCues
                    ? movedCues(item.node, headPositions: positions).encoded
                    : movedSeekHead(item.node, headPositions: positions).encoded
                if bytes != item.bytes {
                    replaced[replacedIndex].bytes = bytes
                    settled = false
                }
            }
            // The head's `SeekHead`s, whose change in length the added room takes up.
            for (itemIndex, seekHead) in layout.seekHeads {
                let bytes = movedSeekHead(seekHead, headPositions: positions).encoded
                guard bytes != layout.items[itemIndex].base,
                      let entryIndex = entries.firstIndex(where: { $0.item == itemIndex })
                else { continue }
                let change = Int64(bytes.count) - Int64(entries[entryIndex].length)
                let room = Int64(entries[paddingEntry].length) - change
                guard room >= 2 else { throw MatroskaEditRefusal.malformed }
                layout.items[itemIndex].base = bytes
                entries[entryIndex].length = UInt64(bytes.count)
                entries[paddingEntry].length = UInt64(room)
                settled = false
            }
            if settled {
                try settleSegmentHeader()
                return
            }
        }
        throw MatroskaEditRefusal.malformed
    }

    private func movedSeekHead(_ node: EBMLNode, headPositions: [UInt64]) -> EBMLNode {
        MatroskaHeadLayout.moved(
            node,
            oldSegmentDataOffset: file.segmentDataOffset,
            newSegmentDataOffset: 0
        ) { id, absolute in
            newRelative(
                of: id,
                at: absolute - file.segmentDataOffset,
                headPositions: headPositions
            )
        }
    }

    private func movedCues(_ cues: EBMLNode, headPositions: [UInt64]) -> EBMLNode {
        var node = cues
        node.updateChildren(MatroskaRewrite.cuePointID) { point in
            point.updateChildren(MatroskaRewrite.cueTrackPositionsID) { positions in
                let fields: Set = [
                    MatroskaRewrite.cueClusterPositionID,
                    MatroskaRewrite.cueCodecStateID
                ]
                positions.updateChildren(where: { fields.contains($0.id) }, change: { field in
                    let value = field.data.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                    // A codec state of 0 means the track's own private data, not a position.
                    guard field.id == MatroskaRewrite.cueClusterPositionID || value != 0 else { return }
                    let id: UInt32? = field.id == MatroskaRewrite.cueClusterPositionID
                        ? MatroskaHead.cluster : nil
                    let moved = newRelative(of: id, at: value, headPositions: headPositions)
                    field.payload = .data(
                        EBMLEncoding.unsignedData(moved, width: field.data.count)
                    )
                })
            }
        }
        return node
    }

    /// The segment's size, in the width it had while that holds it.
    private mutating func settleSegmentHeader() throws {
        guard let size = file.segmentSize else { return }
        let width = Int(file.segmentDataOffset - file.segmentOffset) - 4
        let newSize = newSegmentSize(size)
        newSegmentSizeWidth = newSize <= EBMLEncoding.largestSize(width: width)
            ? width : EBMLEncoding.minimalWidth(newSize)
        newSegmentDataOffset = file.segmentOffset + 4 + UInt64(newSegmentSizeWidth)
    }

    private func newSegmentSize(_ size: UInt64) -> UInt64 {
        let growth = replaced.reduce(headGrowth) { $0 + Int64($1.bytes.count) - Int64(
            $1.oldLength
        ) }
        return UInt64(Int64(size) + growth)
    }

    /// The new file, piece by piece.
    func pieces() -> [MatroskaRewrite.Piece] {
        var pieces: [MatroskaRewrite.Piece] = []
        if file.segmentOffset > 0 { pieces.append(.copy(offset: 0, length: file.segmentOffset)) }
        if let size = file.segmentSize {
            pieces.append(.bytes(Data(
                EBMLEncoding.idBytes(MatroskaRewrite.segmentID)
                    + EBMLEncoding.sizeBytes(newSegmentSize(size), width: newSegmentSizeWidth)
            )))
        } else {
            pieces.append(
                .copy(
                    offset: file.segmentOffset,
                    length: file.segmentDataOffset - file.segmentOffset
                )
            )
        }
        for entry in entries {
            guard let itemIndex = entry.item else {
                pieces.append(.bytes(Data(EBMLEncoding.void(length: Int(entry.length)) ?? [])))
                continue
            }
            let item = layout.items[itemIndex]
            if item.isVoid {
                pieces.append(.copy(offset: item.offset, length: item.length))
            } else if let bytes = item.bytes {
                pieces.append(.bytes(Data(bytes)))
            } else {
                pieces.append(.copy(offset: item.offset, length: item.length))
            }
        }
        var cursor = firstCluster
        for element in replaced {
            pieces.append(.copy(offset: cursor, length: element.offset - cursor))
            pieces.append(.bytes(Data(element.bytes)))
            cursor = element.offset + element.oldLength
        }
        pieces.append(.copy(offset: cursor, length: file.source.length - cursor))
        return pieces.filter { $0.length > 0 }
    }
}
