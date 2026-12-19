import Foundation

/// What an edit of a song's other tags does to the entries of its tag (PLAN.md §M46 ▸ Slice 14), the same
/// for a FLAC file's comments, an MP3's frames and an M4A's items: which entries are written again, with
/// which values, what is added after them, and how the list should read once written.
///
/// **An entry is written again only where one of its values changed**, and an entry may hold several: a 2.4
/// frame's values each have a row. The ones the list does not show stay in it.
///
/// **A renamed tag is a new one in the old one's place**, since in ID3 and MP4 the name decides what kind
/// of entry it is.
struct SoundOtherTagsPlan {
    /// What becomes of one entry.
    struct Change: Equatable {
        /// Its values as they should be, beside the ones it had (`SoundTagEntry.values`), `nil` for one
        /// taken away.
        var values: [String?]
        /// The tags that take its place under another name, written after it.
        var renamed: [MediaTagEntry] = []
    }

    /// The entries to write again, by their index.
    var changes: [Int: Change] = [:]
    /// The tags to write after every entry.
    var added: [MediaTagEntry] = []
    /// The list as the reader should find it, but for the names in ``vanishing``.
    let expected: [MediaTagEntry]
    /// The names a changed tag may leave the list under: one that lost its field to another spelling and
    /// now repeats it.
    var vanishing: Set<String> = []

    var isEmpty: Bool {
        changes.isEmpty && added.isEmpty
    }

    /// The plan for giving `entries`, the tag as the reader sorted it, the other tags `edit`. `replaced`
    /// are the entries the same save writes a field into, and `original` what the reader made of the song.
    init(
        _ edit: SoundOtherTags?,
        entries: [SoundTagEntry],
        replaced: Set<Int>,
        original: MediaTags
    ) throws {
        guard let edit, edit.hasChanges else {
            expected = original.other
            return
        }
        let listing = SoundTagEditing.listing(entries)
        guard listing.map(\.tag) == original.other, edit.original == original.other else {
            throw SoundEditRefusal.unusualTag
        }
        guard edit.isValid else { throw SoundEditRefusal.unusualTagName }
        let rows = edit.rows.filter { !SoundOtherTags.trimmed($0.value).isEmpty }
        let byOrigin = Dictionary(
            rows.compactMap { row in row.origin.map { ($0, row) } }
        ) { first, _ in first }
        var expected: [MediaTagEntry] = []
        // An entry the reader lists after the rest comes after the added ones too.
        var last: [MediaTagEntry] = []
        for (origin, place) in listing.enumerated() {
            let isLast = entries[place.entry].isListedLast
            let row = byOrigin[origin]
            if let row, edit.isUntouched(row) {
                if isLast { last.append(place.tag) } else { expected.append(place.tag) }
            } else {
                var change = changes[place.entry] ?? Change(
                    values: entries[place.entry].values.map(Optional.some)
                )
                change.values[place.value] = nil
                if let row {
                    // The field's edit takes the entry away, so the row has nowhere to go.
                    guard !replaced.contains(place.entry) else { throw SoundEditRefusal.unusualTagName }
                    let value = SoundOtherTags.trimmed(row.value)
                    try Self.check(value)
                    if row.name == place.tag.name {
                        change.values[place.value] = value
                        let tag = MediaTagEntry(name: row.name, value: value)
                        if isLast { last.append(tag) } else { expected.append(tag) }
                        if place.field != nil { vanishing.insert(row.name) }
                    } else {
                        let tag = MediaTagEntry(name: edit.canonicalName(row.name), value: value)
                        // Only the entry's own name is listed last, so under another it goes to the end.
                        if isLast { added.append(tag) } else { change.renamed.append(tag) }
                    }
                }
                changes[place.entry] = change
            }
            let endsEntry = !listing.indices.contains(origin + 1) || listing[origin + 1].entry != place.entry
            if endsEntry, let renamed = changes[place.entry]?.renamed { expected += renamed }
        }
        for row in rows where row.origin == nil {
            let value = SoundOtherTags.trimmed(row.value)
            try Self.check(value)
            added.append(MediaTagEntry(name: edit.canonicalName(row.name), value: value))
        }
        self.expected = expected + added + last
    }

    private static func check(_ value: String) throws {
        if value.utf8.count > SoundTagLimits.textBytes { throw SoundEditRefusal.textTooLong }
    }
}

/// What a form's editor answers of the list of other tags once it has written the tag: how it should read,
/// and the names that may leave it.
struct SoundOtherTagsOutcome {
    /// `nil` where the edit leaves them alone.
    let expected: [MediaTagEntry]?
    let vanishing: Set<String>

    init(_ plan: SoundOtherTagsPlan, vanishing: Set<String>) {
        expected = plan.isEmpty ? nil : plan.expected
        self.vanishing = vanishing.union(plan.vanishing)
    }

    /// Nothing of the tag changed.
    init() {
        expected = nil
        vanishing = []
    }
}

extension SoundTagEditing {
    /// One of the other tags, and the value of the entry it was read from.
    struct ListedTag: Equatable {
        let entry: Int
        let value: Int
        let tag: MediaTagEntry
        /// The field the entry was offered to and lost to another spelling.
        let field: MediaTagsBuilder.Field?
    }

    /// The other tags `entries` read as, in the reader's order, each with the entry it came from: the
    /// reader's own settling (`MediaTagsBuilder`) over every entry's values.
    static func listing(_ entries: [SoundTagEntry]) -> [ListedTag] {
        var builder = MediaTagsBuilder()
        var places: [ListedTag] = []
        let order = entries.indices.filter { !entries[$0].isListedLast }
            + entries.indices.filter { entries[$0].isListedLast }
        for index in order {
            let entry = entries[index]
            for (valueIndex, value) in entry.values.enumerated() {
                let trimmed = SoundOtherTags.trimmed(value)
                guard !trimmed.isEmpty else { continue }
                builder.add(value, name: entry.listedName, field: entry.field, rank: entry.rank)
                places.append(
                    ListedTag(
                        entry: index,
                        value: valueIndex,
                        tag: MediaTagEntry(name: entry.listedName, value: trimmed),
                        field: entry.field
                    )
                )
            }
        }
        return builder.listed().map { places[$0] }
    }

    /// The other tags of a song as its table edits them, `entries` being its tag as sorted and `original`
    /// what the reader made of the whole file, or `nil` where the file keeps some of them elsewhere too: an
    /// M4A's old text atoms.
    static func otherTags(
        _ entries: [SoundTagEntry],
        form: SoundOtherTags.Form,
        original: MediaTags
    ) -> SoundOtherTags? {
        let listing = listing(entries)
        guard listing.map(\.tag) == original.other else { return nil }
        return SoundOtherTags(form: form, read: listing.map { .init(tag: $0.tag, field: $0.field) })
    }
}
