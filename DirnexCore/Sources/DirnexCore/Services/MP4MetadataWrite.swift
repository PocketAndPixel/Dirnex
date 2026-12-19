import Foundation

/// Writing an M4A's tags into iTunes' items, `moov/udta/meta/ilst` (PLAN.md §M46 ▸ Slice 6).
///
/// **The `moov` box is edited in memory**: the items the edit replaces are written again, every other
/// item byte for byte, and `ilst` and the boxes around it given their new sizes. Then the new `moov` goes
/// back where it was:
///
/// - **in the same bytes**, where a `free` box after `ilst` or after `moov` takes the difference, as
///   iTunes leaves inside `meta` and `afconvert` leaves after `moov` (2 873 bytes, made 2026-12-17);
/// - **at the end**, where `moov` is last, as FFmpeg writes an M4A without `+faststart`, so the file grows
///   or shrinks by the difference and nothing else moves;
/// - **before the sound, moved by the difference and 4 KiB of room**, where `moov` comes first with no
///   room, which writes the file again from `moov` on. Every chunk offset past `moov` moves by as much, as
///   TagLib and Mutagen do. A fragmented file, whose fragments carry offsets of their own, is refused.
///
/// The development Mac and its share hold no M4A of their own (probed 2026-12-17), so the shapes are
/// FFmpeg's and `afconvert`'s.
///
/// Only iTunes' items are written. Tags kept where a film keeps them, QuickTime's keyed items and its old
/// text atoms, are Slice 7's: an edit of a field one of them holds is refused (`unusualTag`).
///
/// **The cover goes into `covr`** (`MP4Edit.editCover`, PLAN.md §M46 ▸ Slice 10), inside `moov`, so a
/// cover added to a file whose `moov` comes first with no room moves the sound by its size.
enum MP4MetadataWrite {
    /// The plan for giving `file`, read from `source`, the tags `edited`, the cover `cover` and the other
    /// tags `other`, or `nil` where they are its own, with the chunk offsets the file's sample tables should
    /// hold once written.
    static func plan(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        file: MP4File,
        source: any RandomAccessByteSource
    ) throws -> (plan: SoundTagPlan, chunkOffsets: [UInt64])? {
        let original = file.tags
        let changes = edited.changes(from: SoundMetadata(original))
        let pictures = try SoundPictureChange(cover, pictures: original.pictures, source: source)
        let changesTags = !changes.isEmpty || other?.hasChanges == true
        guard changesTags || pictures != nil else { return nil }
        try SoundTagLimits.check(edited)
        let found = try movie(in: source)
        var moov = found.moov
        let movie = found.top[found.index]
        if let pictures {
            try moov.editCover(pictures, pictures: original.pictures, moovStart: movie.start)
        }
        var others = SoundOtherTagsOutcome()
        if changesTags {
            try refuseOtherForms(moov, changed: SoundTagEditing.builderFields(changes))
            others = try moov.editItems(
                edited.normalized,
                changes: changes,
                other: other,
                original: original
            )
        }
        let delta = moov.bytes.count - Int(movie.end - movie.start)
        let oldMoov = try source.read(at: movie.start, count: Int(movie.end - movie.start))
        let oldOffsets = MP4Edit(bytes: [UInt8](oldMoov)).chunkOffsets()
        let after = found.top[(found.index + 1)...]
        let replacement: SoundFileEdit.Replacement
        var offsets = oldOffsets
        if delta == 0 {
            replacement = .init(
                offset: movie.start,
                original: oldMoov,
                replacement: Data(moov.bytes)
            )
        } else if let free = after.first, isFree(free), free.headerSize == 8,
                  Int(free.end - free.start) - delta == 0 || Int(free.end - free.start) - delta >= 8 {
            let size = Int(free.end - free.start) - delta
            let room = size == 0 ? Data() : freeBox(size)
            replacement = try .init(
                offset: movie.start,
                original: source.read(at: movie.start, count: Int(free.end - movie.start)),
                replacement: Data(moov.bytes) + room
            )
        } else if after.allSatisfy(isFree) {
            replacement = try .init(
                offset: movie.start,
                original: source.read(at: movie.start, count: Int(source.length - movie.start)),
                replacement: Data(moov.bytes)
            )
        } else if delta <= -8 {
            replacement = .init(
                offset: movie.start,
                original: oldMoov,
                replacement: Data(moov.bytes) + freeBox(-delta)
            )
        } else {
            let shift = delta + SoundTagLimits.room
            offsets = oldOffsets.map { $0 >= movie.end ? $0 + UInt64(shift) : $0 }
            try moov.shiftChunkOffsets(from: movie.end, by: shift)
            replacement = .init(
                offset: movie.start,
                original: oldMoov,
                replacement: Data(moov.bytes) + freeBox(SoundTagLimits.room)
            )
        }
        let plan = SoundTagPlan(
            edit: SoundFileEdit([replacement], fileLength: source.length),
            expected: edited.normalized,
            other: others.expected,
            vanishing: others.vanishing,
            pictures: pictures?.slots(count: original.pictures.count)
                ?? SoundPictureSlot.unchanged(original.pictures.count)
        )
        return (plan, offsets)
    }

    /// The file's boxes, which of them is its `moov`, and that one read into memory.
    private struct Movie {
        let top: [TopBox]
        let index: Int
        let moov: MP4Edit
    }

    /// The `moov` of the file in `source`, refusing a file whose one this does not edit.
    private static func movie(in source: any RandomAccessByteSource) throws -> Movie {
        let top = try topLevel(source)
        guard !top.contains(where: { $0.type == "moof" }), top.count(where: { $0.type == "moov" }) == 1,
              let index = top.firstIndex(where: { $0.type == "moov" })
        else { throw SoundEditRefusal.unusualLayout }
        let length = top[index].end - top[index].start
        guard length <= moovLimit else { throw SoundEditRefusal.unusualLayout }
        let moov = MP4Edit(bytes: try [UInt8](source.read(at: top[index].start, count: Int(length))))
        guard moov.bytes.count == Int(length) else { throw SoundEditRefusal.unusualLayout }
        return Movie(top: top, index: index, moov: moov)
    }

    /// iTunes' items of the file in `source` as the reader sorts them.
    static func tagEntries(in source: any RandomAccessByteSource) throws -> [SoundTagEntry] {
        let moov = try movie(in: source).moov
        var reader = MP4BoxReader(source: DataByteSource(Data(moov.bytes)))
        return try moov.entries(moov.items(), reader: &reader)
    }

    /// The most of a `moov` read into memory: an audiobook of ten hours has six megabytes of sizes.
    private static let moovLimit: UInt64 = 256 * 1024 * 1024

    // MARK: - The file's boxes

    struct TopBox: Equatable {
        let type: String
        let start: UInt64
        let headerSize: UInt64
        let end: UInt64
    }

    /// The file's top-level boxes in order, refusing one that runs past the end or says nothing of its
    /// size, which could not be told apart from a damaged file.
    static func topLevel(_ source: any RandomAccessByteSource) throws -> [TopBox] {
        var boxes: [TopBox] = []
        var offset: UInt64 = 0
        while source.length - offset >= 8 {
            let header = try source.read(at: offset, count: 16)
            var size = UInt64(MP4Bytes.uint32(header, at: 0))
            var headerSize: UInt64 = 8
            if size == 1 {
                size = MP4Bytes.uint64(header, at: 8)
                headerSize = 16
            }
            guard size >= headerSize, size <= source.length - offset else { throw SoundEditRefusal.unusualLayout }
            boxes.append(TopBox(
                type: MP4Bytes.fourCC(header, at: 4),
                start: offset,
                headerSize: headerSize,
                end: offset + size
            ))
            offset += size
        }
        return boxes
    }

    static func isFree(_ box: TopBox) -> Bool {
        box.type == "free" || box.type == "skip"
    }

    static func freeBox(_ size: Int) -> Data {
        MP4Edit.box("free", [UInt8](repeating: 0, count: size - 8)).data
    }

    /// Refuses an edit of a field the file also keeps where a film does: in QuickTime's keyed items, or
    /// in an old text atom in `udta`.
    private static func refuseOtherForms(_ moov: MP4Edit, changed: Set<MediaTagsBuilder.Field>) throws {
        let movie = moov.children(of: nil)
        if let meta = movie.first(where: { $0.type == "meta" }) {
            let children = moov.children(of: meta)
            if let keysBox = children.first(where: { $0.type == "keys" }),
               let list = children.first(where: { $0.type == "ilst" }) {
                let keys = MP4Metadata.keys(Data(moov.bytes[keysBox.bodyStart..<keysBox.end]))
                for item in moov.children(of: list) {
                    let index = item.type.unicodeScalars.reduce(0) { $0 << 8 | Int($1.value & 0xFF) }
                    if keys.indices.contains(index - 1), let field = MP4Metadata.keyedFields[
                        keys[index - 1]
                    ],
                        changed.contains(field) { throw SoundEditRefusal.unusualTag }
                }
            }
        }
        if let userData = movie.first(where: { $0.type == "udta" }) {
            for atom in moov.children(of: userData) where atom.type.first == "©" {
                if let field = MP4Metadata.fields[atom.type], changed.contains(field) {
                    throw SoundEditRefusal.unusualTag
                }
            }
        }
    }

    // MARK: - Reading back

    /// Whether `reread`, the file once written, reads as `original` with the plan's tags: the same tracks
    /// and length, every chunk where the plan put it, and the tags as edited.
    static func readsAsPlanned(
        _ reread: MP4File,
        original: MP4File,
        plan: SoundTagPlan,
        chunkOffsets: [UInt64],
        source: any RandomAccessByteSource
    ) throws -> Bool {
        guard reread.duration == original.duration, reread.encoder == original.encoder,
              reread.tracks.map(TrackLook.init) == original.tracks.map(TrackLook.init),
              let movie = try topLevel(source).first(where: { $0.type == "moov" })
        else { return false }
        let moov = try [UInt8](source.read(at: movie.start, count: Int(movie.end - movie.start)))
        return MP4Edit(bytes: moov).chunkOffsets() == chunkOffsets
            && SoundTagEditing.readsAsEdited(
                reread.tags,
                expected: plan.expected,
                original: original.tags,
                other: plan.other,
                vanishing: plan.vanishing,
                pictures: plan.pictures
            )
    }

    /// What a track is, where it is left out: a text track's samples move with the sound.
    private struct TrackLook: Equatable {
        let id: UInt32
        let kind: MP4Track.Kind
        let format: String
        let language: String?
        let name: String?
        let isEnabled: Bool
        let channels: Int?
        let shape: MP4TrackShape
        let samples: Int

        init(_ track: MP4Track) {
            id = track.id
            kind = track.kind
            format = track.format
            language = track.language
            name = track.name
            isEnabled = track.isEnabled
            channels = track.channels
            shape = track.shape
            samples = track.samples.samples.count
        }
    }
}
