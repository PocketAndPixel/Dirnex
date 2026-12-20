/// What Get Info changes across several songs at once (PLAN.md §M46 ▸ Slice 8): the fields an album's
/// songs share, each set to one value in every song, or cleared.
///
/// A field the edit does not name stays as each song has it. The title and the track number are each
/// song's own and are not offered. A count goes only where the song has the number it counts, since ID3 and
/// MP4 keep a count only after its number (`SoundEditRefusal.countWithoutNumber`): setting "of 12" across
/// an album leaves a song with no track number as it was, rather than refusing the song.
///
/// **The cover goes to every song alike** (PLAN.md §M46 ▸ Slice 10): one picture set in each, or each
/// song's taken away. A song that already has that picture first as its front cover is left as it was.
public struct SoundBatchEdit: Equatable, Sendable {
    public enum Field: CaseIterable, Hashable, Sendable {
        case artist
        case album
        case albumArtist
        case trackCount
        case discNumber
        case discCount
        case date
        case genre
        case composer
        case comment
    }

    /// The fields the edit writes. A field named here with no value in ``values`` is cleared.
    public var fields: Set<Field>
    /// The value of each field in ``fields``; the rest are not read.
    public var values: SoundMetadata
    /// What the edit does to every song's cover, `nil` to leave the pictures alone.
    public var cover: SoundCoverEdit?

    public init(
        fields: Set<Field> = [],
        values: SoundMetadata = SoundMetadata(),
        cover: SoundCoverEdit? = nil
    ) {
        self.fields = fields
        self.values = values
        self.cover = cover
    }

    /// Whether the edit changes nothing in any song.
    public var isEmpty: Bool {
        fields.isEmpty && cover == nil
    }

    /// `song` with this edit.
    public func applied(to song: SoundMetadata) -> SoundMetadata {
        var edited = song
        for field in fields {
            switch field {
            case .artist: edited.artist = values.artist
            case .album: edited.album = values.album
            case .albumArtist: edited.albumArtist = values.albumArtist
            case .date: edited.date = values.date
            case .genre: edited.genre = values.genre
            case .composer: edited.composer = values.composer
            case .comment: edited.comment = values.comment
            case .discNumber: edited.discNumber = values.discNumber
            case .trackCount, .discCount: break
            }
        }
        // The counts last, against the numbers as the edit leaves them.
        if fields.contains(.trackCount), edited.trackNumber != nil { edited.trackCount = values.trackCount }
        if fields.contains(.discCount), edited.discNumber != nil { edited.discCount = values.discCount }
        // A disc number the edit took away takes its count with it.
        if fields.contains(.discNumber), edited.discNumber == nil { edited.discCount = nil }
        return edited
    }

    /// The text of `field` in `song`, a number as its digits: what the sheet shows and compares.
    public static func text(of field: Field, in song: SoundMetadata) -> String? {
        switch field {
        case .artist: song.artist
        case .album: song.album
        case .albumArtist: song.albumArtist
        case .date: song.date
        case .genre: song.genre
        case .composer: song.composer
        case .comment: song.comment
        case .trackCount: song.trackCount.map(String.init)
        case .discNumber: song.discNumber.map(String.init)
        case .discCount: song.discCount.map(String.init)
        }
    }
}
