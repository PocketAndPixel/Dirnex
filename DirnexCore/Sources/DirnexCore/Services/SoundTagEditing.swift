import Foundation

/// One entry of a song's tags as the reader sorted it (`MediaTagsBuilder`): the field it offered its
/// values to, if any, at which rank, and the name it is listed under when the field took another value.
struct SoundTagEntry: Equatable, Sendable {
    var field: MediaTagsBuilder.Field?
    var rank: Int
    /// Its values as the reader adds them, untrimmed.
    var values: [String]
    /// The name the reader lists it under in `MediaTags.other`.
    var listedName: String
    /// Whether the reader lists it after every other entry, wherever it stands: an M4A's `©enc`.
    var isListedLast = false

    init(
        field: MediaTagsBuilder.Field?,
        rank: Int = 0,
        values: [String],
        listedName: String,
        isListedLast: Bool = false
    ) {
        self.field = field
        self.rank = rank
        self.values = values
        self.listedName = listedName
        self.isListedLast = isListedLast
    }
}

/// What an edit of a song's tags replaces, and how it is read back (PLAN.md §M46 ▸ Slice 6), the same for
/// a FLAC file's comments, an MP3's ID3 frames and an M4A's items.
///
/// **An edit writes a field into every entry Get Info showed it from**, and leaves every entry Get Info
/// listed apart under its own name. A field can be filled by several spellings (`DATE` and `YEAR`, ID3's
/// `TDRC` and `TYER`), and the reader takes the first-ranked one the file has. So the entries at that
/// rank are replaced, and so is an entry at another rank that only repeated the field's value, which the
/// reader hid. An entry at another rank with a value of its own was listed under its name, and stays: the
/// person saw it there, apart from the field they changed. The share's files never write a field twice
/// under two spellings at once (probed 2026-12-17), so the rule settles cases that are rare.
enum SoundTagEditing {
    /// The reader's fields an edit of `field` changes.
    static func builderFields(_ field: SoundMetadata.Field) -> [MediaTagsBuilder.Field] {
        switch field {
        case .title: [.title]
        case .artist: [.artist]
        case .album: [.album]
        case .albumArtist: [.albumArtist]
        case .track: [.track, .trackCount]
        case .disc: [.disc, .discCount]
        case .date: [.date]
        case .genre: [.genre]
        case .composer: [.composer]
        case .comment: [.comment]
        }
    }

    /// The reader's fields an edit of `fields` changes.
    static func builderFields(_ fields: Set<SoundMetadata.Field>) -> Set<MediaTagsBuilder.Field> {
        Set(fields.flatMap(builderFields))
    }

    /// The indices of `entries` an edit of `field` to `edited` replaces: those the reader showed in the
    /// field, and those mapped to it that showed nothing, an empty value. A field the edit empties takes
    /// every entry mapped to it, or the one listed apart would fill it once read again. `original` is what
    /// the reader made of them.
    static func replaced(
        _ entries: [SoundTagEntry],
        field changed: SoundMetadata.Field,
        edited: SoundMetadata,
        original: MediaTags
    ) -> Set<Int> {
        var replaced: Set<Int> = []
        for field in builderFields(changed) {
            let mapped = entries.indices.filter { entries[$0].field == field }
            if isEmptied(field, by: edited) {
                replaced.formUnion(mapped)
                continue
            }
            let shown = mapped.filter { !values(entries[$0]).isEmpty }
            replaced.formUnion(mapped.filter { values(entries[$0]).isEmpty })
            guard let best = shown.map({ entries[$0].rank }).min() else { continue }
            let winning = Set(
                shown.filter { entries[$0].rank == best }.flatMap { values(entries[$0]) }
            )
            for index in shown {
                let entry = entries[index]
                if entry.rank == best || isHidden(
                    entry,
                    field: field,
                    winning: winning,
                    original: original
                ) {
                    replaced.insert(index)
                }
            }
        }
        return replaced
    }

    /// Whether `edited` leaves the reader's `field` with no value.
    private static func isEmptied(_ field: MediaTagsBuilder.Field, by edited: SoundMetadata) -> Bool {
        let edited = edited.normalized
        return switch field {
        case .title: edited.title == nil
        case .artist: edited.artist == nil
        case .album: edited.album == nil
        case .albumArtist: edited.albumArtist == nil
        case .track: edited.trackNumber == nil
        case .trackCount: edited.trackCount == nil
        case .disc: edited.discNumber == nil
        case .discCount: edited.discCount == nil
        case .date: edited.date == nil
        case .genre: edited.genre == nil
        case .composer: edited.composer == nil
        case .comment: edited.comment == nil
        default: false
        }
    }

    /// A place in a tag once edited: an entry kept as it was, or a changed field's new entries.
    enum Slot: Equatable {
        case kept(Int)
        case field(SoundMetadata.Field)
    }

    /// The tag's new order, and the entries each changed field replaces: every entry kept in its place,
    /// and a field's new entries where the first it replaced stood, or after everything for a field the
    /// file did not have, in the order of `SoundMetadata.Field`.
    static func layout(
        _ entries: [SoundTagEntry],
        edited: SoundMetadata,
        changes: Set<SoundMetadata.Field>,
        original: MediaTags
    ) -> (slots: [Slot], replaced: [SoundMetadata.Field: [Int]]) {
        var owner: [Int: SoundMetadata.Field] = [:]
        var replacedBy: [SoundMetadata.Field: [Int]] = [:]
        for field in SoundMetadata.Field.allCases where changes.contains(field) {
            let indices = replaced(entries, field: field, edited: edited, original: original).sorted(
            )
            replacedBy[field] = indices
            for index in indices { owner[index] = field }
        }
        var slots: [Slot] = []
        var placed: Set<SoundMetadata.Field> = []
        for index in entries.indices {
            guard let field = owner[index] else {
                slots.append(.kept(index))
                continue
            }
            if placed.insert(field).inserted { slots.append(.field(field)) }
        }
        for field in SoundMetadata.Field.allCases where changes.contains(field) && !placed.contains(
            field
        ) {
            slots.append(.field(field))
        }
        return (slots, replacedBy)
    }

    /// Whether the reader hid `entry`, which lost its field to another rank, as a repeat of what the field
    /// shows (`MediaTagsBuilder.isShown`).
    private static func isHidden(
        _ entry: SoundTagEntry,
        field: MediaTagsBuilder.Field,
        winning: Set<String>,
        original: MediaTags
    ) -> Bool {
        let entryValues = values(entry)
        switch field {
        case .track, .disc:
            return entryValues.allSatisfy { MediaTagsBuilder.position($0) != nil }
        case .trackCount:
            return entryValues.allSatisfy { MediaTagsBuilder.integer($0) == original.trackCount }
        case .discCount:
            return entryValues.allSatisfy { MediaTagsBuilder.integer($0) == original.discCount }
        default:
            return entryValues.allSatisfy(winning.contains)
        }
    }

    /// An entry's values as the reader keeps them: trimmed, the empty ones dropped.
    private static func values(_ entry: SoundTagEntry) -> [String] {
        entry.values.map { $0.trimmingCharacters(in: SoundMetadata.trimmed) }.filter { !$0.isEmpty }
    }

    /// The names the reader lists an entry under that may leave `MediaTags.other` when `fields` change:
    /// every entry mapped to one of them, which the edit replaced or whose value now repeats the field's.
    static func vanishing(_ entries: [SoundTagEntry], fields: Set<SoundMetadata.Field>) -> Set<
        String
    > {
        let changed = builderFields(fields)
        return Set(entries.compactMap { entry in
            entry.field.map(changed.contains) == true ? entry.listedName : nil
        })
    }

    // MARK: - Reading back

    /// Whether `reread`, the tags the reader finds in the file once written, read as `expected` in the
    /// fields an edit makes, and as `original` in everything else: the copyright, the label, the pictures
    /// in the order `pictures` gives, each kept one as it was and a new cover as written, and the other
    /// tags, `other` where an edit changed them (PLAN.md §M46 ▸ Slice 14), of which only those named in
    /// `vanishing` may be gone and none may be new.
    static func readsAsEdited(
        _ reread: MediaTags,
        expected: SoundMetadata,
        original: MediaTags,
        other: [MediaTagEntry]? = nil,
        vanishing: Set<String>,
        pictures: [SoundPictureSlot]
    ) -> Bool {
        guard SoundMetadata(reread).normalized == expected.normalized,
              reread.copyright == original.copyright, reread.publisher == original.publisher,
              picturesRead(reread.pictures, as: pictures, original: original.pictures)
        else { return false }
        var remaining = reread.other[...]
        for entry in other ?? original.other {
            if remaining.first == entry {
                remaining = remaining.dropFirst()
            } else if !vanishing.contains(entry.name) {
                return false
            }
        }
        return remaining.isEmpty
    }

    /// Whether `reread` are the pictures `slots` name: each kept one as `original` had it, the new cover as
    /// written.
    private static func picturesRead(
        _ reread: [MediaPicture],
        as slots: [SoundPictureSlot],
        original: [MediaPicture]
    ) -> Bool {
        guard reread.count == slots.count else { return false }
        return zip(reread, slots).allSatisfy { picture, slot in
            switch slot {
            case let .kept(index):
                original.indices.contains(index) && PictureLook(picture) == PictureLook(
                    original[index]
                )
            case let .cover(cover):
                cover.isWritten(as: picture)
            }
        }
    }

    /// What a picture is, where it is left out: a whole write moves it.
    private struct PictureLook: Equatable {
        let type: Int?
        let mimeType: String?
        let description: String?
        let width: Int?
        let height: Int?
        let storedSize: UInt64
        let isUnsynchronised: Bool

        init(_ picture: MediaPicture) {
            type = picture.type
            mimeType = picture.mimeType
            description = picture.description
            width = picture.width
            height = picture.height
            storedSize = picture.storedSize
            isUnsynchronised = picture.isUnsynchronised
        }
    }
}
