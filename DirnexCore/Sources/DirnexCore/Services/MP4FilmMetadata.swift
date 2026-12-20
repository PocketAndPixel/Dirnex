import Foundation

/// What Get Info lets a person change in an MP4 or a MOV (PLAN.md §M46 ▸ Slice 7): the title, and each
/// track's name, language and whether it is enabled. The rest of the file is what a muxer or a camera
/// measured, and stays as it is.
///
/// Read from an `MP4File`, changed by the panel, and handed to `MP4FilmSave`, which writes only what
/// differs from the file. An empty title or name is no title or name.
public struct MP4FilmMetadata: Equatable, Sendable {
    public struct Track: Equatable, Sendable {
        /// The track's number in its header, which an edit finds it by.
        public let id: UInt32
        public var name: String?
        /// A BCP 47 tag, or `nil` where the file names none this reads: a Macintosh language number in an
        /// MP4, or one no language has. A track left `nil` keeps what it has, and one emptied of a
        /// language it had gets "und". A QuickTime movie's Macintosh number reads as the tag it stands for
        /// ("en" for 0), and stays a number until the language is changed.
        public var language: String?
        /// Whether it plays unless another of its group is picked: its header's first flag.
        public var isEnabled: Bool

        public init(id: UInt32, name: String? = nil, language: String? = nil, isEnabled: Bool = true) {
            self.id = id
            self.name = name
            self.language = language
            self.isEnabled = isEnabled
        }

        init(_ track: MP4Track) {
            self.init(
                id: track.id,
                name: track.name,
                language: track.language.map(MatroskaLanguage.tag(forStored:)),
                isEnabled: track.isEnabled
            )
        }

        /// The track as an edit compares it, and as the reader gives it back: the name cut at a NUL and
        /// trimmed, none for an empty one, and the language as one spelling of its tag ("rus", "RU" and
        /// "ru" are one).
        var normalized: Track {
            var track = self
            track.name = name.flatMap(MP4FilmMetadata.text)
            track.language = language.flatMap(MP4FilmMetadata.languageTag)
            return track
        }
    }

    public var title: String?
    public var tracks: [Track]

    public init(title: String? = nil, tracks: [Track] = []) {
        self.title = title
        self.tracks = tracks
    }

    public init(_ file: MP4File) {
        self.init(title: file.tags.title, tracks: file.tracks.map(Track.init))
    }

    /// The metadata as an edit compares it: two values that are equal here write the same file.
    public var normalized: MP4FilmMetadata {
        MP4FilmMetadata(
            title: title.flatMap { SoundMetadata(title: $0).normalized.title },
            tracks: tracks.map(\.normalized)
        )
    }

    /// The track whose header numbers it `id`.
    public func track(id: UInt32) -> Track? {
        tracks.first { $0.id == id }
    }

    /// `text` as the reader gives a name back: up to its first NUL, trimmed, `nil` for nothing.
    static func text(_ text: String) -> String? {
        let kept = String(text.unicodeScalars.prefix { $0 != "\0" }).trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return kept.isEmpty ? nil : kept
    }

    /// One spelling of a language: its tag as BCP 47 writes it, a three-letter code given as its
    /// two-letter one where there is one. `nil` for an empty one.
    static func languageTag(_ language: String) -> String? {
        let trimmed = language.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return MatroskaLanguage.tag(forStored: MatroskaLanguage.canonicalTag(trimmed) ?? trimmed)
    }
}

/// Why an edit of a film's metadata is not written (PLAN.md §M46 ▸ Slice 7). Nothing was.
public enum MP4FilmEditRefusal: Error, Equatable, Sendable {
    /// A layout the writer does not change: a fragmented file, one with no `moov` or several, a box whose
    /// size runs past the end or says nothing of it, or a header past 256 MiB.
    case unusualLayout
    /// A title or a name longer than a tag field is given here (64 KiB), or a name longer than a MOV's
    /// handler can count (255 bytes) where the file keeps it there.
    case textTooLong
    /// A language that is not a BCP 47 tag.
    case notALanguage
    /// The edit names a track the file does not have, or leaves one out.
    case tracksDiffer
}
