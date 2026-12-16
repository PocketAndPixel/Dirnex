import Foundation

/// What an edit of a song's tags writes, and how it is checked once written (PLAN.md §M46 ▸ Slice 6): the
/// form's own planner makes one.
struct SoundTagPlan: Sendable {
    let edit: SoundFileEdit
    /// The fields as the reader should find them: the edit, as the form keeps it.
    let expected: SoundMetadata
    /// The names that may leave the other tags (`SoundTagEditing.vanishing`).
    let vanishing: Set<String>
}

/// Writing a FLAC file's tags into its `VORBIS_COMMENT` block (PLAN.md §M46 ▸ Slice 6).
///
/// **Every metadata block is laid out again in its order**, the comment block edited, and the last
/// `PADDING` block grown or shrunk so the blocks end where the first frame starts, as libFLAC's own
/// writer does with padding to use. Every one of the share's 1 158 files ends its metadata with padding,
/// 1 007 bytes at least and 8 192 at the median (probed 2026-12-17), and a comment block is 243 bytes at
/// the median, so almost every edit is written in place.
///
/// **A picture between the comments and the padding moves with them.** 763 files put a picture there,
/// 51 KB at the median and up to 7 MB, so a longer comment block moves it by the difference. The blocks
/// keep their order rather than leaving a hole, which only a padding block could fill.
///
/// **An edit past the padding writes the whole file again**: the blocks, with 8 KiB of padding as the
/// reference encoder leaves, then the frames moved after them.
enum FLACMetadataWrite {
    private enum Block {
        static let padding: UInt8 = 1
        static let comment: UInt8 = 4
    }

    /// One metadata block: its type byte without the last-block flag, and its body.
    private struct Item {
        var type: UInt8
        var body: Data
    }

    /// The plan for giving `file`, read from `source`, the tags `edited`, or `nil` where they are its own.
    static func plan(
        _ edited: SoundMetadata,
        file: FLACFile,
        source: any RandomAccessByteSource
    ) throws -> SoundTagPlan? {
        let original = file.tags
        let changes = edited.changes(from: SoundMetadata(original))
        guard !changes.isEmpty else { return nil }
        try SoundTagLimits.check(edited)
        let regionStart = try (ID3v2Tag.length(at: 0, in: source) ?? 0) + 4
        let region = try source.read(at: regionStart, count: Int(file.audioStart - regionStart))
        guard UInt64(region.count) == file.audioStart - regionStart else { throw FLACError.damaged }
        var items = try Self.items(in: region)
        let commentIndex = items.firstIndex { $0.type == Block.comment }
        let block = commentIndex.flatMap { VorbisCommentBlock(items[$0].body) }
            ?? VorbisCommentBlock(vendor: Data(), entries: [])
        let (comments, vanishing) = block.edited(edited, changes: changes, original: original)
        let body = comments.encoded
        guard body.count <= 0xFF_FFFF else { throw SoundEditRefusal.textTooLong }
        if let commentIndex {
            items[commentIndex].body = body
        } else {
            let padding = items.last?.type == Block.padding ? items.count - 1 : items.count
            items.insert(Item(type: Block.comment, body: body), at: padding)
        }
        let laidOut = Self.layOut(items, length: region.count)
        let edit = SoundFileEdit(
            [.init(offset: regionStart, original: region, replacement: laidOut)],
            fileLength: source.length
        )
        return SoundTagPlan(edit: edit, expected: edited.normalized, vanishing: vanishing)
    }

    /// The blocks in `region`, every metadata block from the first to the one marked last.
    private static func items(in region: Data) throws -> [Item] {
        var items: [Item] = []
        var cursor = region.startIndex
        while cursor + 4 <= region.endIndex {
            let header = region[cursor]
            let size = Int(region[cursor + 1]) << 16 | Int(region[cursor + 2]) << 8 | Int(
                region[cursor + 3]
            )
            guard cursor + 4 + size <= region.endIndex else { throw FLACError.damaged }
            items.append(
                Item(type: header & 0x7F, body: Data(region[cursor + 4..<cursor + 4 + size]))
            )
            cursor += 4 + size
            if header & 0x80 != 0 { break }
        }
        guard cursor == region.endIndex else { throw FLACError.damaged }
        return items
    }

    /// The blocks' bytes, filling `length` where they fit in it: the last block grown or shrunk if it is
    /// padding, or a padding block added. Past `length`, the blocks with 8 KiB of padding at the end.
    private static func layOut(_ items: [Item], length: Int) -> Data {
        var items = items
        let endsInPadding = items.last?.type == Block.padding
        if endsInPadding { items.removeLast() }
        let used = items.reduce(0) { $0 + 4 + $1.body.count }
        if used == length { return encode(items) }
        if length - used >= 4 {
            items.append(Item(type: Block.padding, body: Data(count: length - used - 4)))
        } else {
            items.append(Item(type: Block.padding, body: Data(count: SoundTagLimits.flacPadding)))
        }
        return encode(items)
    }

    /// The blocks with their headers, the last one marked so.
    private static func encode(_ items: [Item]) -> Data {
        var data = Data()
        for (index, item) in items.enumerated() {
            let isLast = index == items.count - 1
            let size = item.body.count
            data.append(item.type | (isLast ? 0x80 : 0))
            data.append(
                contentsOf: [UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)]
            )
            data.append(item.body)
        }
        return data
    }

    // MARK: - Reading back

    /// Whether `reread`, the file once written, reads as `original` with the plan's tags: the same stream,
    /// its frames where the plan moved them, and the tags as edited.
    static func readsAsPlanned(_ reread: FLACFile, original: FLACFile, plan: SoundTagPlan) -> Bool {
        reread.sampleRate == original.sampleRate && reread.channels == original.channels
            && reread.bitsPerSample == original.bitsPerSample && reread.totalSamples == original.totalSamples
            && reread.hasChecksum == original.hasChecksum && reread.vendor == original.vendor
            && reread.audioStart == plan.edit.newOffset(of: original.audioStart)
            && SoundTagEditing.readsAsEdited(
                reread.tags,
                expected: plan.expected,
                original: original.tags,
                vanishing: plan.vanishing
            )
    }
}
