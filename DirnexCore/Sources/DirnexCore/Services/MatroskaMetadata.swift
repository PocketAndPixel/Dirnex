import Foundation

/// What Get Info lets a person change in a Matroska or WebM file (PLAN.md §M46 ▸ Slice 4): the title,
/// and each track's name, language and four flags. The rest of the file is what a muxer or a camera
/// measured, and stays as it is.
///
/// Read from a `MatroskaFile`, changed by the panel, and handed to `MatroskaMetadataSave`, which
/// writes only what differs from the file. An empty title or name is no title or name, as the file
/// would say by leaving the element out.
public struct MatroskaMetadata: Equatable, Sendable {
    public struct Track: Equatable, Sendable {
        /// The track's number, which its blocks name it by and which an edit finds it by.
        public let number: UInt64
        public var name: String?
        /// A BCP 47 tag, whichever of the two elements the file spells it in (`MatroskaLanguage`).
        public var language: String
        public var isDefault: Bool
        public var isForced: Bool
        public var isCommentary: Bool
        public var isHearingImpaired: Bool

        public init(
            number: UInt64,
            name: String? = nil,
            language: String = "en",
            isDefault: Bool = true,
            isForced: Bool = false,
            isCommentary: Bool = false,
            isHearingImpaired: Bool = false
        ) {
            self.number = number
            self.name = name
            self.language = language
            self.isDefault = isDefault
            self.isForced = isForced
            self.isCommentary = isCommentary
            self.isHearingImpaired = isHearingImpaired
        }

        init(_ track: MatroskaTrack) {
            self.init(
                number: track.number,
                name: track.name,
                language: MatroskaLanguage.tag(forStored: track.language),
                isDefault: track.isDefault,
                isForced: track.isForced,
                isCommentary: track.isCommentary,
                isHearingImpaired: track.isHearingImpaired
            )
        }

        /// The track as an edit compares it: no name and an empty one are the same.
        var normalized: Track {
            var track = self
            if track.name?.isEmpty == true { track.name = nil }
            return track
        }
    }

    public var title: String?
    public var tracks: [Track]

    public init(title: String? = nil, tracks: [Track] = []) {
        self.title = title
        self.tracks = tracks
    }

    public init(_ file: MatroskaFile) {
        self.init(title: file.info.title, tracks: file.tracks.map(Track.init))
    }

    /// The metadata as an edit compares it, with empty strings read as none: two values that are equal
    /// here write the same file.
    public var normalized: MatroskaMetadata {
        MatroskaMetadata(
            title: title?.isEmpty == true ? nil : title,
            tracks: tracks.map(\.normalized)
        )
    }

    /// The track numbered `number`.
    public func track(number: UInt64) -> Track? {
        tracks.first { $0.number == number }
    }
}
