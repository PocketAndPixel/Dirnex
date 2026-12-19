import Foundation

/// What a person may change of a song in Get Info (PLAN.md §M46 ▸ Slice 6): the tags a player shows. The
/// copyright, the label, the cover and every other tag stay as the file has them.
///
/// It starts from the core's own reading (``init(_:)``), which already settled which of a file's
/// spellings fills each field (`MediaTagsBuilder`). An edit writes a field into every entry that showed
/// it, and leaves alone an entry Get Info listed apart under its own name (`SoundTagEditing`).
public struct SoundMetadata: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var trackCount: Int?
    public var discNumber: Int?
    public var discCount: Int?
    /// As the tag writes it: "2005", "2005-03-01".
    public var date: String?
    public var genre: String?
    public var composer: String?
    public var comment: String?

    public init(
        title: String? = nil,
        artist: String? = nil,
        album: String? = nil,
        albumArtist: String? = nil,
        trackNumber: Int? = nil,
        trackCount: Int? = nil,
        discNumber: Int? = nil,
        discCount: Int? = nil,
        date: String? = nil,
        genre: String? = nil,
        composer: String? = nil,
        comment: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.trackNumber = trackNumber
        self.trackCount = trackCount
        self.discNumber = discNumber
        self.discCount = discCount
        self.date = date
        self.genre = genre
        self.composer = composer
        self.comment = comment
    }

    /// What the core read of the song.
    public init(_ tags: MediaTags) {
        self.init(
            title: tags.title,
            artist: tags.artist,
            album: tags.album,
            albumArtist: tags.albumArtist,
            trackNumber: tags.trackNumber,
            trackCount: tags.trackCount,
            discNumber: tags.discNumber,
            discCount: tags.discCount,
            date: tags.date,
            genre: tags.genre,
            composer: tags.composer,
            comment: tags.comment
        )
    }

    /// The same, as a reader would give it back: each text trimmed as the reader trims a value, an empty
    /// one taken as none, and a number below one taken as none. Two values that mean the same compare
    /// equal.
    public var normalized: SoundMetadata {
        func text(_ value: String?) -> String? {
            let trimmed = value?.trimmingCharacters(in: Self.trimmed)
            return trimmed?.isEmpty == false ? trimmed : nil
        }
        func number(_ value: Int?) -> Int? {
            value.flatMap { $0 > 0 ? $0 : nil }
        }
        return SoundMetadata(
            title: text(title),
            artist: text(artist),
            album: text(album),
            albumArtist: text(albumArtist),
            trackNumber: number(trackNumber),
            trackCount: number(trackCount),
            discNumber: number(discNumber),
            discCount: number(discCount),
            date: text(date),
            genre: text(genre),
            composer: text(composer),
            comment: text(comment)
        )
    }

    /// What the reader trims from both ends of a value (`MediaTagsBuilder.add`).
    static let trimmed = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)

    /// The fields an edit can change, the track and the disc each with its count, since every form
    /// keeps the two together or side by side.
    enum Field: CaseIterable, Sendable {
        case title
        case artist
        case album
        case albumArtist
        case track
        case disc
        case date
        case genre
        case composer
        case comment
    }

    /// The fields that differ from `original`, both normalized.
    func changes(from original: SoundMetadata) -> Set<Field> {
        let one = original.normalized
        let two = normalized
        var fields: Set<Field> = []
        if one.title != two.title { fields.insert(.title) }
        if one.artist != two.artist { fields.insert(.artist) }
        if one.album != two.album { fields.insert(.album) }
        if one.albumArtist != two.albumArtist { fields.insert(.albumArtist) }
        if one.trackNumber != two.trackNumber || one.trackCount != two.trackCount { fields.insert(
            .track
        ) }
        if one.discNumber != two.discNumber || one.discCount != two.discCount { fields.insert(.disc) }
        if one.date != two.date { fields.insert(.date) }
        if one.genre != two.genre { fields.insert(.genre) }
        if one.composer != two.composer { fields.insert(.composer) }
        if one.comment != two.comment { fields.insert(.comment) }
        return fields
    }

    /// The text of a field, for the forms that keep each as text.
    func text(_ field: Field) -> String? {
        switch field {
        case .title: title
        case .artist: artist
        case .album: album
        case .albumArtist: albumArtist
        case .date: date
        case .genre: genre
        case .composer: composer
        case .comment: comment
        case .track, .disc: nil
        }
    }

    /// A position and its count: the track's or the disc's.
    func position(_ field: Field) -> (number: Int?, count: Int?) {
        field == .disc ? (discNumber, discCount) : (trackNumber, trackCount)
    }
}

/// Why an edit of a song's tags cannot be written. Nothing is written when one is refused.
public enum SoundEditRefusal: Error, Equatable, Sendable {
    /// A count with no number: ID3 and MP4 keep a count only after its number.
    case countWithoutNumber
    /// A track or a disc past what the form holds: 65 535 in an MP4.
    case numberTooLarge
    /// A value longer than a tag field is given here, 64 KiB.
    case textTooLong
    /// A tag added or renamed under a name these tags cannot hold it by: one Get Info shows as a field, one
    /// another tag has, or one a FLAC file cannot spell (`SoundOtherTags.Problem`).
    case unusualTagName
    /// A tag in a shape the writer leaves alone: ID3v2.2, an ID3v2 tag unsynchronised as a whole, with an
    /// extended header or a footer, or an MP4's tags kept where a film's are (QuickTime's keyed items or
    /// its old text atoms).
    case unusualTag
    /// A file laid out in a way the writer does not change: a fragmented MP4, or one whose boxes say a
    /// size it cannot grow.
    case unusualLayout
    /// The edit needs the whole file written, and it is larger than one is written here, 1 GiB.
    case tooLargeToWriteWhole
}

/// The longest text one field is given: far above any real title or comment, and the bound
/// `MatroskaEditRefusal` keeps a film's title to.
enum SoundTagLimits {
    static let textBytes = 64 * 1024
    /// The most room a whole write leaves for later edits, in each form: FLAC's padding as the reference
    /// encoder writes it, and room after an ID3 tag and an MP4's `moov` as a rewritten film's head gets.
    static let flacPadding = 8192
    static let room = 4096

    /// Refuses a text past ``textBytes``.
    static func check(_ edited: SoundMetadata) throws(SoundEditRefusal) {
        for field in SoundMetadata.Field.allCases {
            if let text = edited.text(field), text.utf8.count > textBytes { throw .textTooLong }
        }
    }

    /// `number` written as text, zero-padded to the width of `previous` where that was written with a
    /// leading zero: 504 of the share's FLAC files write "03" (probed 2026-12-17).
    static func numberText(_ number: Int, like previous: String?) -> String {
        let text = String(number)
        guard let previous = previous?.trimmingCharacters(in: .whitespaces), previous.count > text.count,
              previous.hasPrefix("0"), previous.allSatisfy(\.isNumber)
        else { return text }
        return String(repeating: "0", count: previous.count - text.count) + text
    }
}
