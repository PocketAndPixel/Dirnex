import Foundation

/// A Vorbis comment block as stored, for an edit (PLAN.md §M46 ▸ Slice 6): the vendor's bytes and every
/// entry's, each kept byte for byte unless the edit replaces it.
struct VorbisCommentBlock: Equatable, Sendable {
    /// The vendor string's bytes, as written.
    var vendor: Data
    /// Every entry's bytes, `NAME=value` in UTF-8, as written.
    var entries: [Data]

    /// The block in `data`, or `nil` where a length runs past its end.
    init?(_ data: Data) {
        var cursor = 0
        func field() -> Data? {
            guard cursor + 4 <= data.count else { return nil }
            let length = Int(RIFFBytes.uint32(data, at: cursor))
            cursor += 4
            guard length <= data.count - cursor else { return nil }
            let start = data.startIndex + cursor
            cursor += length
            return Data(data[start..<start + length])
        }
        guard let vendor = field(), cursor + 4 <= data.count else { return nil }
        let count = Int(RIFFBytes.uint32(data, at: cursor))
        cursor += 4
        var entries: [Data] = []
        for _ in 0..<count {
            guard let entry = field() else { return nil }
            entries.append(entry)
        }
        self.vendor = vendor
        self.entries = entries
    }

    init(vendor: Data, entries: [Data]) {
        self.vendor = vendor
        self.entries = entries
    }

    /// The block's bytes: every length little-endian.
    var encoded: Data {
        var data = Data()
        func append(_ value: Int) {
            withUnsafeBytes(of: UInt32(value).littleEndian) { data.append(contentsOf: $0) }
        }
        append(vendor.count)
        data.append(vendor)
        append(entries.count)
        for entry in entries {
            append(entry.count)
            data.append(entry)
        }
        return data
    }

    /// An entry's name and value, split at its first `=`; `nil` for one with none, which the reader skips.
    static func split(_ entry: Data) -> (name: String, value: String)? {
        let text = String(bytes: entry, encoding: .utf8) ?? String(
            bytes: entry,
            encoding: .isoLatin1
        ) ?? ""
        guard let equals = text.firstIndex(of: "=") else { return nil }
        return (String(text[..<equals]), String(text[text.index(after: equals)...]))
    }

    // MARK: - Editing

    /// The entries as the reader sorts them.
    func tagEntries() -> [SoundTagEntry] {
        entries.map { entry in
            guard let (name, value) = Self.split(entry) else {
                return SoundTagEntry(field: nil, values: [], listedName: "")
            }
            let key = name.uppercased()
            let mapped = VorbisComments.encodedPictures.contains(key) ? nil : VorbisComments.fields[
                key
            ]
            return SoundTagEntry(
                field: mapped?.0,
                rank: mapped?.1 ?? 0,
                values: [value],
                listedName: name
            )
        }
    }

    /// The block with `edited`'s fields and the other tags `other` written into it where they differ from
    /// `original`, the reader's tags of this block, and how the other tags should read. Every entry the edit
    /// leaves keeps its bytes and its place.
    func edited(
        _ edited: SoundMetadata,
        changes: Set<SoundMetadata.Field>,
        other: SoundOtherTags? = nil,
        original: MediaTags
    ) throws -> (block: VorbisCommentBlock, other: SoundOtherTagsOutcome) {
        let tagEntries = tagEntries()
        let (slots, replaced) = SoundTagEditing.layout(
            tagEntries,
            edited: edited,
            changes: changes,
            original: original
        )
        let others = try SoundOtherTagsPlan(
            other,
            entries: tagEntries,
            replaced: Set(replaced.values.flatMap(\.self)),
            original: original
        )
        let names = Names(entries: tagEntries)
        var result: [Data] = []
        for slot in slots {
            switch slot {
            case let .kept(index):
                guard let change = others.changes[index] else {
                    result.append(entries[index])
                    continue
                }
                result += change.values.compactMap(\.self).map {
                    Self.entry(tagEntries[index].listedName, $0)
                }
                result += change.renamed.map { Self.entry($0.name, $0.value) }
            case let .field(field):
                let old = (replaced[field] ?? []).map { tagEntries[$0] }
                result += Self.entries(
                    for: field,
                    edited: edited.normalized,
                    replacing: old,
                    names: names
                )
                .map { Self.entry($0.name, $0.value) }
            }
        }
        result += others.added.map { Self.entry($0.name, $0.value) }
        return (
            VorbisCommentBlock(vendor: vendor, entries: result),
            SoundOtherTagsOutcome(
                others,
                vanishing: SoundTagEditing.vanishing(tagEntries, fields: changes)
            )
        )
    }

    /// An entry's bytes.
    private static func entry(_ name: String, _ value: String) -> Data {
        Data("\(name)=\(value)".utf8)
    }

    /// The names new entries are written under: each field's own, in lower case where the file writes
    /// every name it has that way, as FFmpeg does (622 of the share's FLAC files spell `title` so).
    private struct Names {
        let lowercase: Bool

        init(entries: [SoundTagEntry]) {
            let named = entries.map(\.listedName).filter { $0.contains { $0.isLetter } }
            lowercase = !named.isEmpty && named.allSatisfy { $0 == $0.lowercased() }
        }

        func spelled(_ name: String) -> String {
            lowercase ? name.lowercased() : name
        }
    }

    private static let canonical: [SoundMetadata.Field: String] = [
        .title: "TITLE", .artist: "ARTIST", .album: "ALBUM", .albumArtist: "ALBUMARTIST",
        .date: "DATE",
        .genre: "GENRE", .composer: "COMPOSER", .comment: "COMMENT"
    ]

    /// The new entries for `field`, under the name of the first entry they replace, so the file keeps its
    /// spelling (`YEAR`, `DESCRIPTION`, `Album Artist`), or the field's own.
    private static func entries(
        for field: SoundMetadata.Field,
        edited: SoundMetadata,
        replacing old: [SoundTagEntry],
        names: Names
    ) -> [(name: String, value: String)] {
        guard field == .track || field == .disc else {
            guard let value = edited.text(field) else { return [] }
            let name = old.first?.listedName ?? names.spelled(canonical[field] ?? "COMMENT")
            return [(name, value)]
        }
        let (number, count) = edited.position(field)
        let numberField: MediaTagsBuilder.Field = field == .track ? .track : .disc
        let numberEntry = old.first { $0.field == numberField }
        let countEntry = old.first { $0.field != numberField }
        let numberName = numberEntry?.listedName ?? names.spelled(
            field == .track ? "TRACKNUMBER" : "DISCNUMBER"
        )
        let countName = countEntry?.listedName ?? names.spelled(
            field == .track ? "TRACKTOTAL" : "DISCTOTAL"
        )
        let oldNumber = numberEntry?.values.first
        // "3/12" in one entry, as 9 of the share's files write a track and 34 a disc, stays so.
        if let number, countEntry == nil, let oldNumber, oldNumber.contains("/") {
            let text = count.map { "\(number)/\($0)" } ?? "\(number)"
            return [(numberName, text)]
        }
        var result: [(String, String)] = []
        if let number { result.append(
            (numberName, SoundTagLimits.numberText(number, like: oldNumber))
        ) }
        if let count {
            result.append(
                (countName, SoundTagLimits.numberText(count, like: countEntry?.values.first))
            )
        }
        return result
    }
}
