import Foundation

/// What an edit of a song's tags writes, and how it is checked once written (PLAN.md §M46 ▸ Slice 6): the
/// form's own planner makes one.
struct SoundTagPlan: Sendable {
    let edit: SoundFileEdit
    /// The fields as the reader should find them: the edit, as the form keeps it.
    let expected: SoundMetadata
    /// The other tags as the reader should find them, `nil` where the edit leaves them alone (PLAN.md §M46 ▸
    /// Slice 14).
    var other: [MediaTagEntry]?
    /// The names that may leave the other tags (`SoundTagEditing.vanishing`).
    let vanishing: Set<String>
    /// The pictures as the reader should find them, in order (PLAN.md §M46 ▸ Slice 10).
    let pictures: [SoundPictureSlot]
}

/// Writing a FLAC file's tags into its `VORBIS_COMMENT` block (PLAN.md §M46 ▸ Slice 6), and its cover into
/// a `PICTURE` block (Slice 10).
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
/// **A new cover goes first among the pictures and before the comment block**, the cover it replaces
/// taken out. FFmpeg lists the pictures in block order and AVFoundation shows the first front cover, a
/// picture kept in a Vorbis comment (`METADATA_BLOCK_PICTURE`) counting where its block stands, so the new
/// one comes before that too; macOS draws none (probed 2026-12-18). Before the comments, a later edit of
/// the tags does not move it. Replacing a cover mostly fits in place: a 40 KB one fitted in all 763 of the
/// share's covered files, and a 450 KB one in 289. Adding one mostly does not, since a file with no cover
/// keeps 8 KB of padding at the median: a 40 KB one fitted in 6 of 394.
///
/// **An edit past the padding writes the whole file again**: the blocks, with 8 KiB of padding as the
/// reference encoder leaves, then the frames moved after them.
enum FLACMetadataWrite {
    private enum Block {
        static let padding: UInt8 = 1
        static let comment: UInt8 = 4
        static let picture: UInt8 = 6
    }

    /// One metadata block: its type byte without the last-block flag, and its body.
    private struct Item {
        var type: UInt8
        var body: Data
    }

    /// The plan for giving `file`, read from `source`, the tags `edited`, the cover `cover` and the other
    /// tags `other`, or `nil` where they are its own.
    static func plan(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        file: FLACFile,
        source: any RandomAccessByteSource
    ) throws -> SoundTagPlan? {
        let original = file.tags
        let changes = edited.changes(from: SoundMetadata(original))
        let pictures = try SoundPictureChange(cover, pictures: original.pictures, source: source)
        let changesTags = !changes.isEmpty || other?.hasChanges == true
        guard changesTags || pictures != nil else { return nil }
        try SoundTagLimits.check(edited)
        let (regionStart, region) = try region(of: file, source: source)
        var items = try Self.items(in: region)
        // Found before the comments change, since the blocks' places are the file's as read.
        let removed = try pictures.flatMap {
            try Self.removedBlock($0, items: items, pictures: original.pictures, at: regionStart)
        }
        let commentIndex = items.firstIndex { $0.type == Block.comment }
        var others = SoundOtherTagsOutcome()
        if changesTags {
            let block = commentIndex.flatMap { VorbisCommentBlock(items[$0].body) }
                ?? VorbisCommentBlock(vendor: Data(), entries: [])
            let comments: VorbisCommentBlock
            (comments, others) = try block.edited(
                edited,
                changes: changes,
                other: other,
                original: original
            )
            let body = comments.encoded
            guard body.count <= 0xFF_FFFF else { throw SoundEditRefusal.textTooLong }
            if let commentIndex {
                items[commentIndex].body = body
            } else {
                let padding = items.last?.type == Block.padding ? items.count - 1 : items.count
                items.insert(Item(type: Block.comment, body: body), at: padding)
            }
        }
        if let pictures { Self.edit(&items, pictures, removed: removed) }
        let laidOut = Self.layOut(items, length: region.count)
        let edit = SoundFileEdit(
            [.init(offset: regionStart, original: region, replacement: laidOut)],
            fileLength: source.length
        )
        return SoundTagPlan(
            edit: edit,
            expected: edited.normalized,
            other: others.expected,
            vanishing: others.vanishing,
            pictures: pictures?.slots(count: original.pictures.count)
                ?? SoundPictureSlot.unchanged(original.pictures.count)
        )
    }

    /// The bytes of the file's metadata blocks, and where they start.
    private static func region(
        of file: FLACFile,
        source: any RandomAccessByteSource
    ) throws -> (start: UInt64, bytes: Data) {
        let start = try (ID3v2Tag.length(at: 0, in: source) ?? 0) + 4
        let region = try source.read(at: start, count: Int(file.audioStart - start))
        guard UInt64(region.count) == file.audioStart - start else { throw FLACError.damaged }
        return (start, region)
    }

    /// The entries of `file`'s comment block as the reader sorts them, none where it has no such block.
    static func tagEntries(
        _ file: FLACFile,
        source: any RandomAccessByteSource
    ) throws -> [SoundTagEntry] {
        let items = try items(in: region(of: file, source: source).bytes)
        guard let comments = items.first(where: { $0.type == Block.comment }) else { return [] }
        guard let block = VorbisCommentBlock(comments.body) else { throw FLACError.damaged }
        return block.tagEntries()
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

    // MARK: - The cover

    /// The block a change of the cover takes out, by its index among the blocks, `nil` where it takes
    /// none.
    private static func removedBlock(
        _ change: SoundPictureChange,
        items: [Item],
        pictures: [MediaPicture],
        at regionStart: UInt64
    ) throws -> Int? {
        guard let gone = change.removed else { return nil }
        var offset = regionStart
        for (index, item) in items.enumerated() {
            let body = offset + 4..<offset + 4 + UInt64(item.body.count)
            if item.type == Block.picture, body.contains(pictures[gone].location.lowerBound) { return index }
            offset = body.upperBound
        }
        throw SoundEditRefusal.unusualLayout
    }

    /// `items` with the block at `removed` taken out, and the new cover put before the first picture and
    /// the comment block, whichever comes first, else before the padding. Every `PICTURE` block counts, one
    /// the reader could not make sense of included.
    private static func edit(_ items: inout [Item], _ change: SoundPictureChange, removed: Int?) {
        if let removed { items.remove(at: removed) }
        guard let cover = change.added else { return }
        let first = [
            items.firstIndex { $0.type == Block.picture },
            items.firstIndex { $0.type == Block.comment }
        ].compactMap(\.self).min()
        let at = first ?? (items.last?.type == Block.padding ? items.count - 1 : items.count)
        items.insert(Item(type: Block.picture, body: pictureBody(cover)), at: at)
    }

    /// A `PICTURE` block's body for `cover`, a front cover with no description: every number big-endian,
    /// the size as the picture's own header gives it.
    static func pictureBody(_ cover: SoundCover) -> Data {
        var body = Data()
        func number(_ value: Int) {
            body.append(contentsOf: [24, 16, 8, 0].map { UInt8(value >> $0 & 0xFF) })
        }
        let mime = Data(cover.mimeType.utf8)
        number(MediaPicture.frontCover)
        number(mime.count)
        body += mime
        number(0)
        number(cover.width)
        number(cover.height)
        number(cover.depth)
        number(cover.colors)
        number(cover.data.count)
        body += cover.data
        return body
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
                other: plan.other,
                vanishing: plan.vanishing,
                pictures: plan.pictures
            )
    }
}
