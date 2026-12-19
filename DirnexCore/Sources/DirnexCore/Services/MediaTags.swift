import Foundation

/// What a song says of itself: the tags a player shows, read from whichever form its file keeps them in
/// (PLAN.md §M46 ▸ Slice 2): a FLAC file's Vorbis comments, an MP3's ID3, an MP4's `ilst`.
///
/// **The fields are the ones every form has a place for**, which Slice 6 edits, and the copyright and
/// the label beside them. Everything else a file says in text is kept under the name it gives it, in
/// its order (`other`), so Get Info can list it rather than drop it: 54 different names among the 1 157
/// FLAC files on the development Mac's share (probed 2026-12-16), from `ISRC` and `BPM` to AccurateRip's
/// checksums.
///
/// Values are as the file writes them, trimmed: a date stays "2005" or "2005-03-01", and a genre keeps
/// its own words. A field given several values is joined with "; ". An empty value says nothing, and
/// the 2026-12-16 probe met them in `DATE`, `GENRE`, `ALBUMARTIST` and `COMPOSER`.
public struct MediaTags: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var trackNumber: Int?
    public var trackCount: Int?
    public var discNumber: Int?
    public var discCount: Int?
    /// When it was recorded or released, as written: "2005", "2005-03-01".
    public var date: String?
    public var genre: String?
    public var composer: String?
    public var comment: String?
    public var copyright: String?
    /// The label: ID3's publisher, a Vorbis comment's `ORGANIZATION` or `LABEL`.
    public var publisher: String?
    /// The pictures it carries, a front cover most often, in the file's order.
    public var pictures: [MediaPicture] = []
    /// Every other text tag, by the name the file gives it, in the file's order.
    public var other: [MediaTagEntry] = []

    public init() {}

    /// Whether the file says nothing at all.
    public var isEmpty: Bool {
        self == MediaTags()
    }

    /// What joins a field's values when the file gives it several.
    public static let valueSeparator = "; "
}

/// A tag the fields of `MediaTags` have no place for, as the file names it.
public struct MediaTagEntry: Equatable, Sendable {
    /// The file's own name for it: a Vorbis comment's field name as written, an ID3 frame's under the
    /// name Mp3tag gives it, an MP4 item's four characters or its freeform name.
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// A picture a song carries, its cover most often, located rather than read: a FLAC file's covers on
/// the share run to 4 MB, and the tab reads one only to show it (`data(from:)`).
public struct MediaPicture: Equatable, Sendable {
    /// What the picture is of, as ID3 and FLAC number it: 3 the front cover, 4 the back, 0 anything else.
    /// `nil` for an MP4's, which does not say.
    public var type: Int?
    /// "image/jpeg", or `nil` where the file does not say.
    public var mimeType: String?
    public var description: String?
    /// Its size in pixels, where the file states it: FLAC does, ID3 and MP4 do not.
    public var width: Int?
    public var height: Int?
    /// Where its bytes are in the file.
    public var location: Range<UInt64>
    /// Whether they were written with ID3's unsynchronisation, a zero after every `FF`, to take out.
    public var isUnsynchronised = false

    public init(type: Int?, mimeType: String?, location: Range<UInt64>) {
        self.type = type
        self.mimeType = mimeType
        self.location = location
    }

    /// The front cover's number.
    public static let frontCover = 3

    /// How many bytes it takes in the file.
    public var storedSize: UInt64 {
        location.upperBound - location.lowerBound
    }

    /// The picture's bytes, read from `source`, the file it was found in. Throws what the read throws.
    public func data(from source: any RandomAccessByteSource) throws -> Data {
        let count = Int(clamping: storedSize)
        let stored = try source.read(at: location.lowerBound, count: count)
        return isUnsynchronised ? ID3v2Tag.resynchronised(stored) : stored
    }
}

// MARK: - Building

/// Gathers a file's tags in its order and settles which of them fill `MediaTags`' fields, for every
/// form alike (`VorbisComments`, `ID3v2Tag`, `MP4Metadata`).
///
/// **A field can be named more than one way, and the first-ranked way the file uses wins.** A FLAC file
/// may hold both `DATE` and `YEAR` (97 do on the share), or both `ALBUMARTIST` and `ALBUM ARTIST`. The
/// values under the winning name fill the field; the others go to `other` under their own names, unless
/// they only repeat the field's value.
struct MediaTagsBuilder {
    enum Field: Hashable, CaseIterable {
        case title
        case artist
        case album
        case albumArtist
        case track
        case trackCount
        case disc
        case discCount
        case date
        case genre
        case composer
        case comment
        case copyright
        case publisher
    }

    private struct Candidate {
        let rank: Int
        let name: String
        let value: String
    }

    /// One value as added, mapped or not.
    struct Entry {
        let field: Field?
        let rank: Int
        let name: String
        let value: String
        /// Whether it is listed in `other` when its field took another value.
        let isListedUnused: Bool
    }

    private var candidates: [Field: [Candidate]] = [:]
    /// Every entry, mapped or not, so `other` keeps the file's order.
    private var order: [Entry] = []
    var pictures: [MediaPicture] = []

    /// Adds `value`, named `name` in the file, to `field`, ranked `rank` among the names that fill it (0
    /// first), or to `other` when `field` is `nil`. An empty value is dropped, and so is one that loses
    /// its field when `isListedUnused` is false: ID3v1's, which is ID3v2's cut to 30 bytes.
    mutating func add(
        _ value: String,
        name: String,
        field: Field?,
        rank: Int = 0,
        isListedUnused: Bool = true
    ) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !trimmed.isEmpty else { return }
        order.append(
            Entry(
                field: field,
                rank: rank,
                name: name,
                value: trimmed,
                isListedUnused: isListedUnused
            )
        )
        if let field {
            candidates[field, default: []].append(Candidate(rank: rank, name: name, value: trimmed))
        }
    }

    /// Every value added, in order, with the field it was offered to: what an editor reads of one entry
    /// of a tag, added alone (PLAN.md §M46 ▸ Slice 6).
    var added: [Entry] {
        order
    }

    /// The tags, every field from its best-ranked name, and every other entry in order.
    func build() -> MediaTags {
        settled().tags
    }

    /// The entries of ``added`` the tags list among the others, by their index (PLAN.md §M46 ▸ Slice 14).
    func listed() -> [Int] {
        settled().listed
    }

    private func settled() -> (tags: MediaTags, listed: [Int]) {
        var tags = MediaTags()
        var chosen: [Field: (rank: Int, values: [String])] = [:]
        for (field, list) in candidates {
            guard let best = list.map(\.rank).min() else { continue }
            chosen[field] = (best, list.filter { $0.rank == best }.map(\.value))
        }
        let text = { (field: Field) -> String? in
            chosen[field].map { Self.joined($0.values) }
        }
        tags.title = text(.title)
        tags.artist = text(.artist)
        tags.album = text(.album)
        tags.albumArtist = text(.albumArtist)
        tags.date = text(.date)
        tags.genre = text(.genre)
        tags.composer = text(.composer)
        tags.comment = text(.comment)
        tags.copyright = text(.copyright)
        tags.publisher = text(.publisher)
        let track = Self.position(chosen[.track]?.values.first)
        let disc = Self.position(chosen[.disc]?.values.first)
        tags.trackNumber = track?.number
        tags.trackCount = track?.count ?? chosen[.trackCount]?.values.first.flatMap(Self.integer)
        tags.discNumber = disc?.number
        tags.discCount = disc?.count ?? chosen[.discCount]?.values.first.flatMap(Self.integer)
        tags.pictures = pictures
        let listed = order.indices.filter { index in
            let entry = order[index]
            guard let field = entry.field else { return true }
            return entry.isListedUnused && !Self.isShown(
                entry,
                field: field,
                chosen: chosen,
                tags: tags
            )
        }
        tags.other = listed.map { MediaTagEntry(name: order[$0].name, value: order[$0].value) }
        return (tags, listed)
    }

    /// Whether `entry` is already in the field it was offered to: one of the winning values, a
    /// position that read as a number, or a value the field holds anyway.
    private static func isShown(
        _ entry: Entry,
        field: Field,
        chosen: [Field: (rank: Int, values: [String])],
        tags: MediaTags
    ) -> Bool {
        switch field {
        case .track, .disc:
            // A position that is not a number ("A1", a vinyl side) has nowhere else to show.
            return position(entry.value) != nil
        case .trackCount:
            return integer(entry.value) == tags.trackCount
        case .discCount:
            return integer(entry.value) == tags.discCount
        default:
            return chosen[field]?.values.contains(entry.value) == true
        }
    }

    private static func joined(_ values: [String]) -> String {
        var seen: Set<String> = []
        return values.filter { seen.insert($0).inserted }.joined(separator: MediaTags.valueSeparator)
    }

    /// A track or a disc as the tags write it: "3", "03", "3/20", " 3 / 20 ". `nil` for text that does
    /// not open with a number.
    static func position(_ text: String?) -> (number: Int, count: Int?)? {
        guard let text else { return nil }
        let parts = text.split(separator: "/", maxSplits: 1).map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let first = parts.first, let number = integer(first) else { return nil }
        return (number, parts.count > 1 ? integer(parts[1]) : nil)
    }

    /// A whole number written alone, "07" included; `nil` for anything else, and for none at all.
    static func integer(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 9, trimmed.allSatisfy(\.isASCII),
              trimmed.allSatisfy(\.isNumber)
        else { return nil }
        return Int(trimmed)
    }
}
