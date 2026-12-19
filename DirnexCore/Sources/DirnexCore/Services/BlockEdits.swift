/// What an edit of an ``EXIFBlock`` writes: bytes over the block's own, and bytes after its end
/// (PLAN.md §M46 ▸ Slice 11).
///
/// Kept apart from the block, which for a TIFF is the whole file: its pages are edited one after
/// another, and a block of its own for each would copy the file once a page.
struct BlockEdits: Equatable, Sendable {
    struct Patch: Equatable, Sendable {
        let offset: Int
        let bytes: [UInt8]
    }

    /// How long the block was.
    let originalCount: Int
    /// Written over the block in this order, a later one over an earlier.
    private(set) var patches: [Patch] = []
    /// Written after the block's end.
    private(set) var tail: [UInt8] = []

    init(originalCount: Int) {
        self.originalCount = originalCount
    }

    var isEmpty: Bool {
        patches.isEmpty && tail.isEmpty
    }

    /// How long the block is with the edits in it.
    var count: Int {
        originalCount + tail.count
    }

    /// Puts `data` at `offset`, which lies in the block or in what was appended, not across the two.
    mutating func write(_ data: [UInt8], at offset: Int) {
        guard offset >= originalCount else {
            patches.append(Patch(offset: offset, bytes: data))
            return
        }
        let start = offset - originalCount
        tail.replaceSubrange(start..<(start + data.count), with: data)
    }

    mutating func clear(_ range: Range<Int>) {
        write([UInt8](repeating: 0, count: range.count), at: range.lowerBound)
    }

    /// Puts `data` after everything written so far, on an even offset as TIFF wants every value, and
    /// answers where.
    mutating func append(_ data: [UInt8]) -> Int {
        if !count.isMultiple(of: 2) { tail.append(0) }
        let offset = count
        tail += data
        return offset
    }

    /// Writes the edits into the block's own bytes.
    func apply(to bytes: inout [UInt8]) {
        for patch in patches {
            bytes.replaceSubrange(
                patch.offset..<(patch.offset + patch.bytes.count),
                with: patch.bytes
            )
        }
        bytes += tail
    }
}
