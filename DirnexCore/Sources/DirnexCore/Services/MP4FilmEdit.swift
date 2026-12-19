import Foundation

/// What saving an edit of a film's metadata writes into its MP4 or MOV (PLAN.md §M46 ▸ Slice 7).
struct MP4FilmPlan {
    /// Where the new `moov` goes.
    enum Placement: Equatable {
        /// Where the old one was, in its bytes: same size, or the difference taken from a `free` box
        /// inside it or straight after it, or given to a new one.
        case inPlace
        /// Where the old one was, and it is last, so the file grows or shrinks by the difference.
        case atEnd
        /// After everything else: the old one comes first with no room beside it, and becomes a `free`
        /// box of its size. The film no longer starts playing before it has all arrived.
        case moved
    }

    let edit: FileSpliceEdit
    let placement: Placement
    /// The `moov` box once written, and where it starts.
    let moov: Data
    let moovOffset: UInt64
    /// The metadata the file reads as once written, normalized: a language emptied is "und".
    let expected: MP4FilmMetadata
    /// The names the reader may no longer list among the other tags.
    let vanishing: Set<String>
}

/// Planning an edit of a film's metadata (PLAN.md §M46 ▸ Slice 7).
///
/// **The `moov` box is edited in memory** (`MP4Edit`), each field where the file keeps it, and every other
/// byte of it kept. Then the new `moov` goes where the film's samples need not move, since a chunk offset
/// is a position in the file and a film has thousands of them, with gigabytes after the header:
///
/// - **in its old bytes** where it keeps its size, or a `free` box inside it or straight after it takes
///   the difference, or it shrank by enough to leave one;
/// - **at the end** where it is last, as FFmpeg writes a film without `+faststart`;
/// - **after everything else** where it comes first with no room, as GPAC wrote the share's films: its old
///   bytes become a `free` box by a four-byte patch, so nothing else in the file moves and Save writes a
///   few megabytes of a 30 GB film. Oleg chose this over writing the film again (2026-12-17).
///
/// A change that moves nothing writes patches, which the undo journal holds. One that moves megabytes of
/// `moov` writes a stretch of the file, whose two sides the undo store keeps (`UndoStep.restoreFileStretch`).
enum MP4FilmEdit {
    /// The plan for giving `file`, read from `source`, the metadata `edited`, or `nil` where it is the
    /// file's own.
    static func plan(
        _ edited: MP4FilmMetadata,
        file: MP4File,
        source: any RandomAccessByteSource
    ) throws -> MP4FilmPlan? {
        let original = MP4FilmMetadata(file).normalized
        let wanted = try wanted(edited, original: original)
        guard wanted != original else { return nil }
        let top: [MP4MetadataWrite.TopBox]
        do {
            top = try MP4MetadataWrite.topLevel(source)
        } catch {
            throw MP4FilmEditRefusal.unusualLayout
        }
        guard !top.contains(where: { $0.type == "moof" }), top.count(where: { $0.type == "moov" }) == 1,
              let index = top.firstIndex(where: { $0.type == "moov" }),
              top[index].end - top[index].start <= moovLimit
        else { throw MP4FilmEditRefusal.unusualLayout }
        let movie = top[index]
        let oldMoov = try source.read(at: movie.start, count: Int(movie.end - movie.start))
        guard oldMoov.count == Int(movie.end - movie.start) else { throw MP4FilmEditRefusal.unusualLayout }
        let old = MP4Edit(bytes: [UInt8](oldMoov))
        var moov = old
        for (track, before) in zip(wanted.tracks, original.tracks) {
            try moov.edit(track, from: before)
        }
        var vanishing: Set<String> = []
        if wanted.title != original.title {
            let brand = try top.first { $0.type == "ftyp" }.map { try source.read(
                at: $0.start + 8,
                count: 4
            ) }
            vanishing = try moov.setTitle(wanted.title, quickTime: brand == Data("qt  ".utf8))
        }
        // The samples are the film: whatever the edit did, they are where they were.
        let samplesStay = moov.chunkOffsets() == old.chunkOffsets()
            && moov.mediaInformation() == old.mediaInformation()
        guard samplesStay else { throw MP4FilmEditRefusal.unusualLayout }
        // A `free` box inside `moov` takes the difference where there is one.
        let delta = moov.bytes.count - oldMoov.count
        if delta != 0 { try moov.absorb(delta) }
        let new = Data(moov.bytes)
        let placed = try place(
            new,
            movie: movie,
            oldMoov: oldMoov,
            after: top[(index + 1)...],
            source: source
        )
        return MP4FilmPlan(
            edit: placed.edit,
            placement: placed.placement,
            moov: new,
            moovOffset: placed.placement == .moved ? source.length : movie.start,
            expected: wanted,
            vanishing: vanishing
        )
    }

    /// The most of a `moov` read into memory, as for a song's: the share's films carry five megabytes.
    static let moovLimit: UInt64 = 256 * 1024 * 1024

    /// The most an edit writes as patches, which the undo journal holds; past it, a stretch.
    static let journalLimit = MatroskaEditPlan.inPlaceLimit

    /// `edited` checked and normalized, as the file should read once written: a language emptied where
    /// the track had one is "und", and one the reader names none for (a Macintosh number in an MP4) and
    /// the edit left empty is left so.
    private static func wanted(
        _ edited: MP4FilmMetadata,
        original: MP4FilmMetadata
    ) throws -> MP4FilmMetadata {
        guard edited.tracks.map(\.id) == original.tracks.map(\.id) else { throw MP4FilmEditRefusal.tracksDiffer }
        var wanted = edited.normalized
        // Only a language the edit changes has to be a tag: a file's own "zh_CN" stays as it is.
        for (track, before) in zip(wanted.tracks, original.tracks) where track.language != before.language {
            if let language = track.language, MatroskaLanguage.canonicalTag(language) == nil {
                throw MP4FilmEditRefusal.notALanguage
            }
        }
        let texts = [wanted.title] + wanted.tracks.map(\.name)
        if texts.contains(where: { ($0?.utf8.count ?? 0) > SoundTagLimits.textBytes }) {
            throw MP4FilmEditRefusal.textTooLong
        }
        for index in wanted.tracks.indices where wanted.tracks[index].language == nil {
            if original.tracks[index].language != nil {
                wanted.tracks[index].language = MP4FilmMetadata.languageTag("und")
            }
        }
        return wanted
    }

    // MARK: - Placing

    /// Where `new`, the `moov` once edited, goes in place of `movie`, and what that writes.
    private static func place(
        _ new: Data,
        movie: MP4MetadataWrite.TopBox,
        oldMoov: Data,
        after: ArraySlice<MP4MetadataWrite.TopBox>,
        source: any RandomAccessByteSource
    ) throws -> (edit: FileSpliceEdit, placement: MP4FilmPlan.Placement) {
        let delta = new.count - oldMoov.count
        let length = source.length
        if delta == 0 {
            return (sameLength(oldMoov, new, at: movie.start, fileLength: length), .inPlace)
        }
        if let free = after.first, MP4MetadataWrite.isFree(free), free.headerSize == 8 {
            let size = Int(free.end - free.start) - delta
            if size == 0 || size >= 8 {
                let old = try source.read(at: movie.start, count: Int(free.end - movie.start))
                let room = size == 0 ? Data() : MP4MetadataWrite.freeBox(size)
                return (
                    sameLength(old, new + room, at: movie.start, fileLength: length),
                    .inPlace
                )
            }
        }
        if after.allSatisfy(MP4MetadataWrite.isFree) {
            let old = try source.read(at: movie.start, count: Int(length - movie.start))
            // The stretch starts where the two first differ, which is past the header's start: the same
            // bytes need not be written, nor kept.
            let shared = zip(old, new).prefix { $0 == $1 }.count
            let edit = FileSpliceEdit(
                patches: [],
                offset: movie.start + UInt64(shared),
                old: Data(old.dropFirst(shared)),
                new: Data(new.dropFirst(shared)),
                fileLength: length
            )
            return (edit, .atEnd)
        }
        if delta <= -8 {
            let padded = new + MP4MetadataWrite.freeBox(-delta)
            return (sameLength(oldMoov, padded, at: movie.start, fileLength: length), .inPlace)
        }
        // Appended after the last box, which has to end where the file does.
        guard after.last?.end == length else { throw MP4FilmEditRefusal.unusualLayout }
        let marker = FilePatch(
            offset: movie.start + 4,
            original: Data("moov".utf8),
            replacement: Data("free".utf8)
        )
        let edit = FileSpliceEdit(
            patches: [marker],
            offset: length,
            old: Data(),
            new: new,
            fileLength: length
        )
        return (edit, .moved)
    }

    /// `old` written over with `new`, as long, at `offset`: patches where they fit in the journal, else
    /// one stretch from the first byte that differs to the last.
    static func sameLength(_ old: Data, _ new: Data, at offset: UInt64, fileLength: UInt64) -> FileSpliceEdit {
        let before = [UInt8](old)
        let after = [UInt8](new)
        let patches = FilePatch.differences(between: before, and: after, at: offset)
        guard patches.byteCount > journalLimit, let first = patches.first, let last = patches.last else {
            return FileSpliceEdit(patches: patches, fileLength: fileLength)
        }
        let lower = Int(first.offset - offset)
        let upper = Int(last.offset - offset) + last.replacement.count
        return FileSpliceEdit(
            patches: [],
            offset: first.offset,
            old: Data(before[lower..<upper]),
            new: Data(after[lower..<upper]),
            fileLength: fileLength
        )
    }
}

extension MP4Edit {
    /// Takes `delta` bytes from a `free` box inside `moov`, or gives them to it: one among its own boxes,
    /// in `udta`, or in a `meta`, as GoPro and iTunes leave them. A box that takes all of it goes. Answers
    /// whether one could.
    @discardableResult
    mutating func absorb(_ delta: Int) throws -> Bool {
        var places: [[Box]] = [[root]]
        if let userData = child("udta", of: root) {
            places.append([root, userData])
            if let meta = child("meta", of: userData) { places.append([root, userData, meta]) }
        }
        if let meta = child("meta", of: root) { places.append([root, meta]) }
        for ancestors in places {
            guard let parent = ancestors.last else { continue }
            for free in children(of: parent) where free.type == "free" || free.type == "skip" {
                let size = free.end - free.start - delta
                guard free.headerSize == 8, size == 0 || size >= 8 else { continue }
                let room = size == 0 ? [] : Self.box("free", [UInt8](repeating: 0, count: size - 8)).bytes
                try splice(free.start..<free.end, with: room, ancestors: ancestors)
                return true
            }
        }
        return false
    }

    /// Each track's `mdia/minf`, which holds its samples' tables and which no edit here touches.
    func mediaInformation() -> [[UInt8]] {
        children(of: nil).filter { $0.type == "trak" }.map { track in
            guard let media = child("mdia", of: track), let information = child("minf", of: media) else { return [
            ] }
            return Array(bytes[information.start..<information.end])
        }
    }
}
