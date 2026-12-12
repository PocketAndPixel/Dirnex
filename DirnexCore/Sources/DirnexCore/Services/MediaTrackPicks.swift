import Foundation

/// What a subtitle track carries, which its flags or its name say (PLAN.md §M45 ▸ Slice 9).
public enum SubtitleKind: String, Sendable, CaseIterable {
    /// Every line of the film.
    case full
    /// Every line, and the sounds described, for viewers who cannot hear them.
    case hearingImpaired = "sdh"
    /// Only the lines a viewer needs whatever they hear.
    case forced
}

/// What a viewer last chose of the sounds.
public struct SoundPick: Equatable, Sendable {
    public var language: String
    /// The track's name, which tells one studio's dub from another's in the same language.
    public var name: String?

    public init(language: String, name: String? = nil) {
        self.language = language
        self.name = name
    }
}

/// What a viewer last chose of the subtitles.
public enum SubtitlePick: Equatable, Sendable {
    case off
    /// A track of this kind in this language, or in none where the file named none, under this name, and
    /// whether it was one of pictures (PGS) rather than text.
    case track(
        language: String?,
        kind: SubtitleKind,
        name: String? = nil,
        isPicture: Bool = false
    )
}

/// The sound and the subtitles a viewer last picked, which the files opened after that one open on
/// (PLAN.md §M45 ▸ Slice 9): a season's episodes each carry the same choice of tracks, and picking them
/// again in every one is what this saves.
///
/// A language is kept rather than a track, since the next file numbers its own. The track's name goes
/// with it, to choose among several in that language: of the 592 files with sound on this Mac and its
/// shares, 341 have two sounds or more in one, mostly different studios' dubs, and the next file of the
/// folder has one of the same name for 85 % of them (counted 2026-12-12). A file without the language
/// opens as if nothing had been picked, and the pick still holds for the one after it.
public struct MediaTrackPicks: Equatable, Sendable {
    /// The sound picked, or `nil` with none picked.
    public var sound: SoundPick?
    /// The subtitles picked, Off among them, or `nil` with none picked.
    public var subtitle: SubtitlePick?

    public init(sound: SoundPick? = nil, subtitle: SubtitlePick? = nil) {
        self.sound = sound
        self.subtitle = subtitle
    }

    private enum Key {
        static let sound = "sound"
        static let soundName = "soundName"
        static let subtitle = "subtitle"
        static let subtitleLanguage = "subtitleLanguage"
        static let subtitleName = "subtitleName"
        static let subtitleForm = "subtitleForm"
    }

    private static let off = "off"
    /// What `subtitleForm` says of a track of pictures; a track of text leaves it out.
    private static let pictures = "pictures"

    /// Whether a track's name is the one `picked`, which a track without a name never is.
    static func isNamed(_ name: String?, _ picked: String?) -> Bool {
        guard let name, let picked, !name.isEmpty else { return false }
        return name.compare(picked, options: .caseInsensitive) == .orderedSame
    }

    /// The picks `stored` holds. A part it does not hold, or one a newer build wrote that this one does
    /// not know, reads as not picked, and the other is kept.
    public init(stored: [String: String]) {
        sound = stored[Key.sound].map { SoundPick(language: $0, name: stored[Key.soundName]) }
        subtitle = stored[Key.subtitle].flatMap { name in
            if name == Self.off { return .off }
            return SubtitleKind(rawValue: name).map {
                .track(
                    language: stored[Key.subtitleLanguage],
                    kind: $0,
                    name: stored[Key.subtitleName],
                    isPicture: stored[Key.subtitleForm] == Self.pictures
                )
            }
        }
    }

    /// The picks as plain strings, for the app's defaults; empty with nothing picked.
    public var stored: [String: String] {
        var stored: [String: String] = [:]
        stored[Key.sound] = sound?.language
        stored[Key.soundName] = sound?.name
        switch subtitle {
        case nil:
            break
        case .off:
            stored[Key.subtitle] = Self.off
        case let .track(language, kind, name, isPicture):
            stored[Key.subtitle] = kind.rawValue
            stored[Key.subtitleLanguage] = language
            stored[Key.subtitleName] = name
            stored[Key.subtitleForm] = isPicture ? Self.pictures : nil
        }
        return stored
    }
}
