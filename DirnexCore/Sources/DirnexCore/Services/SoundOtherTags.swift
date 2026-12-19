import Foundation

/// A song's other tags as Get Info's table edits them (PLAN.md §M46 ▸ Slice 14): the tags no field of the
/// Audio tab shows (`MediaTags.other`), each a name and a value that can be changed, taken away or added.
///
/// It starts from the core's own reading of the file (`SoundMetadataSave.otherTags(fileAt:)`), and the save
/// writes what differs from it. A row nobody touched is written back byte for byte.
///
/// **A value left empty takes its tag away**, as an emptied field of the tab does, and a new row with no
/// value adds nothing.
///
/// **A tag is written where its name has a place in the file's form** (`BPM` as ID3's `TBPM`, an M4A's
/// `tmpo`), and otherwise in the form's free place under the name as typed: ID3's `TXXX`, an M4A's freeform
/// item. A FLAC file's comments take any name.
public struct SoundOtherTags: Equatable, Sendable {
    /// Where the song keeps its tags, which decides the names it takes.
    public enum Form: Equatable, Sendable {
        /// A FLAC file's Vorbis comments.
        case vorbis
        /// An MP3's ID3v2.
        case id3
        /// An M4A's items.
        case mpeg4
    }

    /// One row of the table.
    public struct Row: Equatable, Sendable {
        /// The tag it started as, by its place in ``original``, or `nil` for one added.
        public let origin: Int?
        public var name: String
        public var value: String
    }

    /// Why a row cannot be saved as it stands.
    public enum Problem: Equatable, Sendable {
        /// A value with no name.
        case noName
        /// A name the Audio tab shows apart from the other tags: the title, the year, the copyright.
        case nameHasField
        /// A name another row has, in a form that keeps one tag a name.
        case nameTaken
        /// A name a FLAC file cannot hold: one with a letter outside ASCII, or with "=".
        case nameNotAllowed
    }

    /// A tag as read, with the field it lost to another spelling, if any: `YEAR` beside a `DATE` of
    /// another value.
    struct Original: Equatable, Sendable {
        let tag: MediaTagEntry
        let field: MediaTagsBuilder.Field?
    }

    public let form: Form
    let read: [Original]
    public private(set) var rows: [Row]

    init(form: Form, read: [Original]) {
        self.form = form
        self.read = read
        rows = read.enumerated().map { Row(origin: $0, name: $1.tag.name, value: $1.tag.value) }
    }

    /// The tags as the file has them.
    public var original: [MediaTagEntry] {
        read.map(\.tag)
    }

    // MARK: - Editing

    /// Adds an empty row at the end, where a new tag is written, and answers its index.
    @discardableResult
    public mutating func addRow() -> Int {
        rows.append(Row(origin: nil, name: "", value: ""))
        return rows.count - 1
    }

    public mutating func removeRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
    }

    public mutating func setName(_ name: String, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].name = name
    }

    public mutating func setValue(_ value: String, at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows[index].value = value
    }

    /// The name the file will list a tag under once it is given `name`: trimmed, and in the spelling of
    /// the place it has in this form, `bpm` as `BPM`.
    public func canonicalName(_ name: String) -> String {
        let name = name.trimmingCharacters(in: SoundMetadata.trimmed)
        return form.places[name.uppercased()] == nil ? name : name.uppercased()
    }

    // MARK: - What it asks

    /// Whether a save has something of these to write.
    public var hasChanges: Bool {
        let kept = rows.filter { !Self.trimmed($0.value).isEmpty }
        return kept.map(\.origin) != read.indices.map(Optional.some)
            || kept.contains { !isUntouched($0) }
    }

    /// Whether every row can be saved.
    public var isValid: Bool {
        rows.indices.allSatisfy { problem(at: $0) == nil }
    }

    /// What is wrong with the row at `index`, `nil` for one that can be saved. A row as the file has it
    /// stands whatever its name, so an odd one blocks no other change, and one with no value is not
    /// written at all.
    public func problem(at index: Int) -> Problem? {
        guard rows.indices.contains(index) else { return nil }
        let row = rows[index]
        let value = Self.trimmed(row.value)
        guard !value.isEmpty, !isUntouched(row) else { return nil }
        if let origin = row.origin, row.name == read[origin].tag.name {
            // "A1" is listed since it is no track number; "3" would be the track.
            let field = read[origin].field
            let isPosition = field == .track || field == .disc
            return isPosition && MediaTagsBuilder.position(value) != nil ? .nameHasField : nil
        }
        let name = canonicalName(row.name)
        if name.isEmpty { return .noName }
        if form.fieldNames.contains(name.uppercased()) { return .nameHasField }
        if form == .vorbis {
            let isAllowed = name.unicodeScalars.allSatisfy { (0x20...0x7D).contains($0.value) && $0 != "=" }
            return isAllowed ? nil : .nameNotAllowed
        }
        let isTaken = rows.indices.contains { other in
            other != index && !Self.trimmed(rows[other].value).isEmpty
                && canonicalName(rows[other].name).uppercased() == name.uppercased()
        }
        return isTaken ? .nameTaken : nil
    }

    /// Whether `row` is a tag as the file has it.
    func isUntouched(_ row: Row) -> Bool {
        guard let origin = row.origin else { return false }
        return row.name == read[origin].tag.name && Self.trimmed(row.value) == read[origin].tag.value
    }

    /// A value as the reader gives it back.
    static func trimmed(_ value: String) -> String {
        value.trimmingCharacters(in: SoundMetadata.trimmed)
    }
}

extension SoundOtherTags.Form {
    /// The names with a place of their own in this form, each with the ID3 frame or the MP4 item that is
    /// it. A FLAC file's comments have none: every name is as good as another.
    var places: [String: String] {
        switch self {
        case .vorbis: [:]
        case .id3: Self.id3Places
        case .mpeg4: Self.mpeg4Places
        }
    }

    private static let id3Places = Dictionary(
        ID3v2Tag.names.map { ($1, $0) }
    ) { first, second in min(first, second) }

    private static let mpeg4Places = Dictionary(
        MP4Metadata.names.map { ($1, $0) }
    ) { first, second in min(first, second) }

    /// The names the Audio tab shows apart from the other tags, upper-cased: a FLAC file's spellings of
    /// the fields, its pictures', and the same for the other forms, where `DESCRIPTION` is a tag like any
    /// other.
    var fieldNames: Set<String> {
        let names = Set(VorbisComments.fields.keys)
        return self == .vorbis ? names.union(VorbisComments.encodedPictures) : names.subtracting(
            ["DESCRIPTION"]
        )
    }
}
