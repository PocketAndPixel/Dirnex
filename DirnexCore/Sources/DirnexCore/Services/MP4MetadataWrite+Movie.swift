import Foundation

/// An MP4's `moov` box in memory, for an edit of its tags (PLAN.md §M46 ▸ Slice 6): found by its boxes,
/// spliced, and given its new sizes.
struct MP4Edit {
    /// The `moov` box, its header first.
    var bytes: [UInt8]

    struct Box: Equatable {
        let type: String
        let start: Int
        let headerSize: Int
        let end: Int

        var bodyStart: Int {
            start + headerSize
        }
    }

    /// The `moov` box itself.
    var root: Box {
        let size = Int(be32(at: 0))
        let headerSize = size == 1 ? 16 : 8
        return Box(type: "moov", start: 0, headerSize: headerSize, end: bytes.count)
    }

    /// The boxes inside `box`, `moov`'s own for `nil`. A `meta` box's start after its version and flags
    /// where it has them, as ISO's does and QuickTime's does not: told apart by where `hdlr` is.
    func children(of box: Box?) -> [Box] {
        let parent = box ?? root
        var start = parent.bodyStart
        if parent.type == "meta", start + 8 <= parent.end, fourCC(at: start + 4) != "hdlr" { start += 4 }
        var found: [Box] = []
        var offset = start
        while parent.end - offset >= 8 {
            var size = Int(be32(at: offset))
            var headerSize = 8
            if size == 1, parent.end - offset >= 16 {
                size = Int(clamping: be64(at: offset + 8))
                headerSize = 16
            } else if size == 0 {
                size = parent.end - offset
            }
            guard size >= headerSize, size <= parent.end - offset else { break }
            found.append(
                Box(
                    type: fourCC(at: offset + 4),
                    start: offset,
                    headerSize: headerSize,
                    end: offset + size
                )
            )
            offset += size
        }
        return found
    }

    // MARK: - Items

    /// iTunes' items, `moov/udta/meta/ilst`, none where the file has none.
    func items() -> [Box] {
        var box = children(of: nil).first { $0.type == "udta" }
        for type in ["meta", "ilst"] { box = box.flatMap { children(of: $0).first { $0.type == type } } }
        return box.map { children(of: $0) } ?? []
    }

    /// Writes `edited`'s changed fields and the other tags `other` into iTunes' items, making `udta`, `meta`
    /// and `ilst` where the file has none, and answers how the other tags should read.
    mutating func editItems(
        _ edited: SoundMetadata,
        changes: Set<SoundMetadata.Field>,
        other: SoundOtherTags? = nil,
        original: MediaTags
    ) throws -> SoundOtherTagsOutcome {
        let userData = children(of: nil).first { $0.type == "udta" }
        let meta = userData.flatMap { children(of: $0).first { $0.type == "meta" } }
        let list = meta.flatMap { children(of: $0).first { $0.type == "ilst" } }
        let items = list.map { children(of: $0) } ?? []
        var reader = MP4BoxReader(source: DataByteSource(Data(bytes)))
        let entries = try entries(items, reader: &reader)
        let (slots, replaced) = SoundTagEditing.layout(
            entries,
            edited: edited,
            changes: changes,
            original: original
        )
        let others = try SoundOtherTagsPlan(
            other,
            entries: entries,
            replaced: Set(replaced.values.flatMap(\.self)),
            original: original
        )
        var body: [UInt8] = []
        for slot in slots {
            switch slot {
            case let .kept(index):
                if let change = others.changes[index] {
                    body += try rewritten(items[index], entry: entries[index], change: change)
                } else {
                    body += bytes[items[index].start..<items[index].end]
                }
            case let .field(field):
                body += try Self.item(for: field, edited: edited)
            }
        }
        body += others.added.flatMap(Self.item)
        let newList = Self.box("ilst", body).bytes
        if let list, let meta, let userData {
            try replaceList(list, in: meta, with: newList, ancestors: [root, userData, meta])
        } else if let meta, let userData {
            let at = children(of: meta).last?.end ?? meta.end
            try splice(at..<at, with: newList, ancestors: [root, userData, meta])
        } else if let userData {
            let at = children(of: userData).last?.end ?? userData.bodyStart
            try splice(at..<at, with: Self.newMeta(newList), ancestors: [root, userData])
        } else {
            let at = children(of: nil).last?.end ?? root.bodyStart
            try splice(
                at..<at,
                with: Self.box("udta", Self.newMeta(newList)).bytes,
                ancestors: [root]
            )
        }
        return SoundOtherTagsOutcome(
            others,
            vanishing: SoundTagEditing.vanishing(entries, fields: changes)
        )
    }

    /// `ilst` replaced by `newList`, a `free` box straight after it taking up the difference where it can,
    /// as iTunes leaves one inside `meta`.
    private mutating func replaceList(
        _ list: Box,
        in meta: Box,
        with newList: [UInt8],
        ancestors: [Box]
    ) throws {
        let delta = newList.count - (list.end - list.start)
        if let free = children(of: meta).first(where: { $0.start == list.end }),
           free.type == "free" || free.type == "skip", free.headerSize == 8 {
            let size = free.end - free.start - delta
            if size == 0 || size >= 8 {
                let room = size == 0 ? [] : Self.box("free", [UInt8](repeating: 0, count: size - 8)).bytes
                try splice(list.start..<free.end, with: newList + room, ancestors: ancestors)
                return
            }
        }
        try splice(list.start..<list.end, with: newList, ancestors: ancestors)
    }

    /// An item as the reader sorts it, read alone through the reader's own `readItem`, under the name `type`
    /// where given.
    func entry(
        _ item: Box,
        as type: String? = nil,
        reader: inout MP4BoxReader
    ) throws -> SoundTagEntry {
        var metadata = MP4Metadata()
        try metadata.readItem(
            MP4Box(type: type ?? item.type, body: UInt64(item.bodyStart)..<UInt64(item.end)),
            reader: &reader
        )
        if let first = metadata.builder.added.first {
            return SoundTagEntry(
                field: first.field,
                rank: first.rank,
                values: metadata.builder.added.map(\.value),
                listedName: first.name
            )
        }
        // An item that shows nothing is replaced with its field's.
        let field: (MediaTagsBuilder.Field, Int)? = switch item.type {
        case "trkn": (.track, 0)
        case "disk": (.disc, 0)
        case "gnre": (.genre, 1)
        default: MP4Metadata.fields[item.type].map { ($0, 0) }
        }
        return SoundTagEntry(field: field?.0, rank: field?.1 ?? 0, values: [], listedName: item.type)
    }

    private static let itemTypes: [SoundMetadata.Field: String] = [
        .title: "©nam", .artist: "©ART", .album: "©alb", .albumArtist: "aART", .date: "©day",
        .genre: "©gen", .composer: "©wrt", .comment: "©cmt"
    ]

    /// The item for `field`: its text in UTF-8 (type 1), or a position and its count in two 16-bit
    /// numbers (type 0), as iTunes writes `trkn` and `disk`.
    static func item(for field: SoundMetadata.Field, edited: SoundMetadata) throws -> [UInt8] {
        switch field {
        case .track, .disc:
            let (number, count) = edited.position(field)
            guard let number else {
                if count != nil { throw SoundEditRefusal.countWithoutNumber }
                return []
            }
            guard number <= 0xFFFF, (count ?? 0) <= 0xFFFF else { throw SoundEditRefusal.numberTooLarge }
            var value: [UInt8] = [0, 0, UInt8(number >> 8), UInt8(number & 0xFF)]
            value += [UInt8((count ?? 0) >> 8), UInt8((count ?? 0) & 0xFF)]
            if field == .track { value += [0, 0] }
            return box(field == .track ? "trkn" : "disk", data(type: 0, value)).bytes
        default:
            guard let text = edited.text(field), let type = itemTypes[field] else { return [] }
            return box(type, data(type: 1, Array(text.utf8))).bytes
        }
    }

    /// A `data` box: its type in the low three bytes of a full box's flags, a locale of zero, the value.
    static func data(type: UInt32, _ value: [UInt8]) -> [UInt8] {
        box(
            "data",
            [0, UInt8(type >> 16 & 0xFF), UInt8(type >> 8 & 0xFF), UInt8(type & 0xFF), 0, 0, 0, 0] + value
        )
        .bytes
    }

    /// A `meta` box holding `list`: ISO's, with a version and flags, and the handler iTunes names, `mdir`
    /// from `appl`.
    static func newMeta(_ list: [UInt8]) -> [UInt8] {
        let handler = box(
            "hdlr",
            [UInt8](repeating: 0, count: 8) + Array("mdirappl".utf8) + [UInt8](
                repeating: 0,
                count: 9
            )
        )
        return box("meta", [0, 0, 0, 0] + handler.bytes + list).bytes
    }

    /// A box with an eight-byte header.
    static func box(_ type: String, _ body: [UInt8]) -> (bytes: [UInt8], data: Data) {
        let size = body.count + 8
        let bytes = [
            UInt8(size >> 24 & 0xFF),
            UInt8(size >> 16 & 0xFF),
            UInt8(size >> 8 & 0xFF),
            UInt8(size & 0xFF)
        ]
            + Array(type.unicodeScalars.map { UInt8($0.value & 0xFF) }) + body
        return (bytes, Data(bytes))
    }

    // MARK: - Sizes

    /// Replaces `range` with `new`, and grows or shrinks each of `ancestors`, which hold it, by the
    /// difference.
    mutating func splice(_ range: Range<Int>, with new: [UInt8], ancestors: [Box]) throws {
        let delta = new.count - range.count
        bytes.replaceSubrange(range, with: new)
        guard delta != 0 else { return }
        for box in ancestors {
            let size = box.end - box.start + delta
            if box.headerSize == 16 {
                for index in 0..<8 { bytes[box.start + 8 + index] = UInt8(
                    UInt64(size) >> (56 - 8 * index) & 0xFF
                ) }
            } else {
                guard be32(at: box.start) != 0, size <= UInt32.max else { throw SoundEditRefusal.unusualLayout }
                for index in 0..<4 { bytes[box.start + index] = UInt8(
                    size >> (24 - 8 * index) & 0xFF
                ) }
            }
        }
    }
}

// MARK: - Chunk offsets

extension MP4Edit {
    /// Every chunk offset in every track's `stco` or `co64`, in the order the tracks and their tables have
    /// them.
    func chunkOffsets() -> [UInt64] {
        tables().flatMap { table in
            let count = Int(be32(at: table.bodyStart + 4))
            let width = table.type == "co64" ? 8 : 4
            return (0..<count).compactMap { index -> UInt64? in
                let at = table.bodyStart + 8 + index * width
                guard at + width <= table.end else { return nil }
                return width == 8 ? be64(at: at) : UInt64(be32(at: at))
            }
        }
    }

    /// Moves every chunk offset at or past `boundary` by `shift`, refusing one `stco` cannot hold.
    mutating func shiftChunkOffsets(from boundary: UInt64, by shift: Int) throws {
        for table in tables() {
            let count = Int(be32(at: table.bodyStart + 4))
            let width = table.type == "co64" ? 8 : 4
            for index in 0..<count {
                let at = table.bodyStart + 8 + index * width
                guard at + width <= table.end else { break }
                let offset = width == 8 ? be64(at: at) : UInt64(be32(at: at))
                guard offset >= boundary else { continue }
                let moved = UInt64(Int64(offset) + Int64(shift))
                if width == 4, moved > UInt32.max { throw SoundEditRefusal.unusualLayout }
                for byte in 0..<width {
                    bytes[at + byte] = UInt8(moved >> UInt64(8 * (width - 1 - byte)) & 0xFF)
                }
            }
        }
    }

    /// Every `stco` and `co64`: `trak/mdia/minf/stbl`.
    private func tables() -> [Box] {
        children(of: nil).filter { $0.type == "trak" }.flatMap { track -> [Box] in
            var level = [track]
            for type in ["mdia", "minf", "stbl"] {
                level = level.flatMap { children(of: $0).filter { $0.type == type } }
            }
            return level.flatMap { children(of: $0).filter { $0.type == "stco" || $0.type == "co64" } }
        }
    }

    // MARK: - Bytes

    func be32(at index: Int) -> UInt32 {
        guard index >= 0, index + 4 <= bytes.count else { return 0 }
        return bytes[index..<index + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }

    func be64(at index: Int) -> UInt64 {
        guard index >= 0, index + 8 <= bytes.count else { return 0 }
        return bytes[index..<index + 8].reduce(0) { $0 << 8 | UInt64($1) }
    }

    func fourCC(at index: Int) -> String {
        guard index >= 0, index + 4 <= bytes.count else { return "" }
        return String(bytes[index..<index + 4].map { Character(Unicode.Scalar($0)) })
    }
}
