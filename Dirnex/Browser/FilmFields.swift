import DirnexCore
import Foundation

/// What the Video tab edits of a film, as its container keeps it (PLAN.md §M46 ▸ Slices 4 and 7): a
/// Matroska or WebM film's title and each track's name, language and four flags, or an MP4's or a MOV's
/// title and each track's name, language and whether it is enabled.
///
/// ``FilmMetadataEditor`` works through it a track at a time, by its row in the list, which is the
/// track's place in the file.
enum FilmFields: Equatable, Sendable {
    case matroska(MatroskaMetadata)
    case mp4(MP4FilmMetadata)

    /// The fields as a save compares them: two values equal here write the same file.
    var normalized: FilmFields {
        switch self {
        case let .matroska(metadata): .matroska(metadata.normalized)
        case let .mp4(metadata): .mp4(metadata.normalized)
        }
    }

    var title: String? {
        get {
            switch self {
            case let .matroska(metadata): metadata.title
            case let .mp4(metadata): metadata.title
            }
        }
        set {
            switch self {
            case var .matroska(metadata):
                metadata.title = newValue
                self = .matroska(metadata)
            case var .mp4(metadata):
                metadata.title = newValue
                self = .mp4(metadata)
            }
        }
    }

    var trackCount: Int {
        switch self {
        case let .matroska(metadata): metadata.tracks.count
        case let .mp4(metadata): metadata.tracks.count
        }
    }

    // MARK: - A track

    func name(at row: Int) -> String? {
        switch self {
        case let .matroska(metadata): metadata.tracks[row].name
        case let .mp4(metadata): metadata.tracks[row].name
        }
    }

    /// Sets the name as typed; an empty one is no name, which the save works out.
    mutating func setName(_ name: String, at row: Int) {
        switch self {
        case var .matroska(metadata):
            metadata.tracks[row].name = name
            self = .matroska(metadata)
        case var .mp4(metadata):
            metadata.tracks[row].name = name
            self = .mp4(metadata)
        }
    }

    /// The track's language as a tag, `nil` where an MP4 names none the reader knows (a Macintosh
    /// language number in an MP4, or one no language has).
    func language(at row: Int) -> String? {
        switch self {
        case let .matroska(metadata): metadata.tracks[row].language
        case let .mp4(metadata): metadata.tracks[row].language
        }
    }

    /// Sets what was typed: a tag in its usual spelling where it is one, as typed where not, which the
    /// field then calls out. An empty field is "und" in Matroska, which always names a language; an MP4
    /// gets "und" from the save for a track that had one, and one that had none keeps what it has.
    mutating func setLanguage(typed: String, at row: Int) {
        let tag = typed.isEmpty ? nil : MatroskaLanguage.canonicalTag(typed) ?? typed
        switch self {
        case var .matroska(metadata):
            metadata.tracks[row].language = tag ?? "und"
            self = .matroska(metadata)
        case var .mp4(metadata):
            metadata.tracks[row].language = tag
            self = .mp4(metadata)
        }
    }

    /// The track's flags, in the order the editor's boxes show them.
    func flags(at row: Int) -> [Bool] {
        switch self {
        case let .matroska(metadata): Self.matroskaFlags.map { metadata.tracks[row][keyPath: $0] }
        case let .mp4(metadata): Self.mp4Flags.map { metadata.tracks[row][keyPath: $0] }
        }
    }

    mutating func setFlag(_ index: Int, to value: Bool, at row: Int) {
        switch self {
        case var .matroska(metadata):
            metadata.tracks[row][keyPath: Self.matroskaFlags[index]] = value
            self = .matroska(metadata)
        case var .mp4(metadata):
            metadata.tracks[row][keyPath: Self.mp4Flags[index]] = value
            self = .mp4(metadata)
        }
    }

    /// `details`, the list's row for the track in `row`, with the flags as edited.
    func flagged(_ details: MediaTrackDetails, at row: Int) -> MediaTrackDetails {
        var details = details
        switch self {
        case let .matroska(metadata):
            let track = metadata.tracks[row]
            details.isDefault = track.isDefault
            details.isForced = track.isForced
            details.isCommentary = track.isCommentary
            details.isHearingImpaired = track.isHearingImpaired
        case let .mp4(metadata):
            details.isEnabled = metadata.tracks[row].isEnabled
        }
        return details
    }

    /// Matroska's flags: the track a player picks, subtitles shown whatever was chosen, a commentary, and
    /// subtitles for the hard of hearing.
    private static var matroskaFlags: [WritableKeyPath<MatroskaMetadata.Track, Bool>] {
        [\.isDefault, \.isForced, \.isCommentary, \.isHearingImpaired]
    }

    /// An MP4's one flag a person sets: whether the track plays.
    private static var mp4Flags: [WritableKeyPath<MP4FilmMetadata.Track, Bool>] {
        [\.isEnabled]
    }
}
