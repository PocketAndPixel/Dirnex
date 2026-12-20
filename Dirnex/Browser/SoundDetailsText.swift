import DirnexCore
import Foundation

/// The words Get Info's Audio tab says a song in (PLAN.md §M46 ▸ Slice 2): the core reads the tags
/// and the sound, and this lays them out as rows in the user's language.
///
/// The values are the file's own and stay as they are. A track or a disc is "3 / 12", the way a tag
/// writes it, which reads the same in every language and needs no catalog entry.
enum SoundDetailsText {
    /// One row of the tab: a caption and what the file says.
    struct Field: Equatable {
        let label: String
        let value: String
    }

    /// The tags' rows in the order a music library lists them, leaving out what the file does not say.
    static func fields(_ tags: MediaTags) -> [Field] {
        var fields: [Field] = []
        func add(_ label: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            fields.append(Field(label: label, value: value))
        }
        add(titleLabel, tags.title)
        add(artistLabel, tags.artist)
        add(albumLabel, tags.album)
        add(albumArtistLabel, tags.albumArtist)
        add(trackLabel, position(tags.trackNumber, of: tags.trackCount))
        add(discLabel, position(tags.discNumber, of: tags.discCount))
        add(dateLabel, tags.date)
        add(genreLabel, tags.genre)
        add(composerLabel, tags.composer)
        add(commentLabel, tags.comment)
        return fields + rights(tags)
    }

    /// The copyright and the publisher, which the tab shows and does not change (PLAN.md §M46 ▸ Slice 6).
    static func rights(_ tags: MediaTags) -> [Field] {
        var fields: [Field] = []
        if let value = tags.copyright, !value.isEmpty {
            fields.append(Field(label: String(
                localized: "Copyright:",
                comment: "Get Info's Audio, Image and App tabs: the copyright notice the file or app carries."
            ), value: value))
        }
        if let value = tags.publisher, !value.isEmpty {
            fields.append(Field(label: String(
                localized: "Publisher:",
                comment: "Get Info's Audio tab: the label or publisher that released the song."
            ), value: value))
        }
        return fields
    }

    // MARK: - Captions

    static var titleLabel: String {
        String(
            localized: "Title:",
            comment: "Get Info's Video, Audio, Image and PDF tabs: the title the file gives itself."
        )
    }

    static var artistLabel: String {
        String(localized: "Artist:", comment: "Get Info's Audio tab: who performs the song.")
    }

    static var albumLabel: String {
        String(localized: "Album:", comment: "Get Info's Audio tab: the album the song is on.")
    }

    static var albumArtistLabel: String {
        String(
            localized: "Album artist:",
            comment: "Get Info's Audio tab: the artist the whole album is filed under, \"Various Artists\"."
        )
    }

    static var trackLabel: String {
        String(
            localized: "Track:",
            comment: "Get Info's Audio tab: the song's place on its disc, \"3 / 12\"."
        )
    }

    static var discLabel: String {
        String(
            localized: "Disc:",
            comment: "Get Info's Audio tab: which disc of a set the song is on, \"1 / 2\"."
        )
    }

    static var dateLabel: String {
        String(
            localized: "Date:",
            comment: "Get Info's Audio tab: when the song came out, as the tag has it: a year or a whole date."
        )
    }

    static var genreLabel: String {
        String(localized: "Genre:", comment: "Get Info's Audio tab: the song's genre.")
    }

    static var composerLabel: String {
        String(localized: "Composer:", comment: "Get Info's Audio tab: who wrote the music.")
    }

    static var commentLabel: String {
        String(localized: "Comment:", comment: "Get Info's Audio tab: the tag's free comment.")
    }

    /// The caption of the sound's line (``sound(_:)``).
    static var soundLabel: String {
        String(
            localized: "Sound:",
            comment: "Get Info's Audio tab: the sound's codec, channels, sample rate, depth and bit rate."
        )
    }

    /// "3 / 12", or "3" when the tag gives no count. A count with no number says nothing about this
    /// song, so it is left out.
    static func position(_ number: Int?, of count: Int?) -> String? {
        guard let number else { return nil }
        guard let count else { return "\(number)" }
        return "\(number) / \(count)"
    }

    /// The sound's line: "FLAC · 2.0 · 48 kHz · 24-bit · 1,234 kb/s", and "MP3 · 2.0 · 44.1 kHz ·
    /// 245 kb/s · Variable rate" for an MP3 whose frames change their rate.
    static func sound(_ track: MediaTrackDetails) -> String {
        var parts = [FilmDetailsText.summary(track)]
        if let depth = track.audio?.bitDepth { parts.append(FilmDetailsText.bitDepth(depth)) }
        if let rate = track.bitRate { parts.append(FilmDetailsText.bitRate(rate)) }
        if track.isVariableBitRate == true {
            parts.append(String(
                localized: "Variable rate",
                comment: "Get Info's Audio tab: a sound whose bit rate changes from frame to frame (VBR)."
            ))
        }
        return parts.joined(separator: " · ")
    }

    /// A value on one line, its line breaks turned into spaces; a row's tooltip keeps them.
    static func oneLine(_ value: String) -> String {
        value.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    /// The picture the tab shows, and the one a cover edit replaces (`MediaTags.coverIndex`): the front
    /// cover, else the first the file holds.
    static func cover(_ tags: MediaTags) -> MediaPicture? {
        tags.coverIndex.map { tags.pictures[$0] }
    }

    /// The picture the tab shows once Remove Cover has taken the cover away (PLAN.md §M46 ▸ Slice 10):
    /// the next by the same rule, `nil` where the cover was the only one.
    static func coverAfterRemoval(_ tags: MediaTags) -> MediaPicture? {
        guard let index = tags.coverIndex else { return nil }
        var rest = tags
        rest.pictures.remove(at: index)
        return cover(rest)
    }
}
