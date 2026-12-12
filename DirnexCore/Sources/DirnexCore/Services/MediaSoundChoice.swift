import Foundation

/// What the sound rule needs to know of a track (PLAN.md §M42 ▸ Sound tracks): Matroska's tracks,
/// AVI's streams, and the app's description of what AVFoundation offers.
public protocol MediaSoundCandidate {
    /// An ISO 639 code or a BCP 47 tag, or `nil` where the file names none, as an AVI never does.
    var soundLanguage: String? { get }
    /// Whether the file marks it as the one to play.
    var isDefault: Bool { get }
    /// Whether it is a commentary or a description of the picture for the blind, which is never the
    /// sound a language picks on its own (`MediaSoundChoice.namesCommentary`).
    var isSecondarySound: Bool { get }
    /// The track's own name, or `nil`.
    var name: String? { get }
}

/// Which sound plays when a file goes up (PLAN.md §M42 ▸ Sound tracks): **the first in the language
/// last picked** (§M45 ▸ Slice 9), else the first in the app's, so a film opens in the language Dirnex
/// itself speaks, and the file's own choice otherwise.
///
/// Within the language picked, the track of the name picked goes first, so a season stays on one studio's
/// dub. Otherwise the file's default wins over the first, so a Russian Dirnex plays Oleg's film's
/// default dub (track 2) rather than the other five Russian tracks. A commentary in the language is
/// passed over, since it is not the film: an English Dirnex finds two English tracks in that film, the
/// DTS original, which nothing here decodes, and "AC3 2.0 Commentary", and plays the file's default,
/// the Russian dub. With no track in the language, the default plays if it decodes, else the first that
/// does, which is the rule Slice 4 shipped.
public enum MediaSoundChoice {
    /// The one of `sounds` that plays first. `sounds` are the ones this Mac decodes, in the file's
    /// order; `picked` is the sound the viewer last picked, and `language` the app's, each `nil` for none.
    /// Neither's language in the file leaves the file's own choice.
    public static func preferred<Sound: MediaSoundCandidate>(
        _ sounds: [Sound],
        picked: SoundPick? = nil,
        language: String?
    ) -> Sound? {
        for (language, name) in [(picked?.language, picked?.name), (language, nil)] {
            let spoken = sounds.filter {
                !$0.isSecondarySound && MediaLanguage.matches($0.soundLanguage, language)
            }
            let choice = spoken.first { MediaTrackPicks.isNamed($0.name, name) }
                ?? spoken.first(where: \.isDefault) ?? spoken.first
            if let choice { return choice }
        }
        return sounds.first(where: \.isDefault) ?? sounds.first
    }

    /// Whether sounds a file marks to play together are one film's languages instead: they name two or
    /// more (PLAN.md §M45 ▸ Slice 6, Oleg, 2026-12-12).
    ///
    /// An MP4's sounds in no alternate group all play at once, which is right for a recording with a
    /// microphone beside the system's sound, and those name one language or none. The muxer behind four
    /// films on Oleg's share puts nothing in a group either, and each of them played its dubs, seven to
    /// nine of them, over one another.
    public static func areLanguages<Sound: MediaSoundCandidate>(_ sounds: [Sound]) -> Bool {
        Set(sounds.compactMap { MediaLanguage.primary($0.soundLanguage) }).count > 1
    }

    /// Whether a track's name says it is a commentary. Most files say it no other way: Matroska's
    /// `FlagCommentary` is a late addition to the format, and no file on Oleg's Mac sets it, the film's
    /// "AC3 2.0 Commentary" among them. English alone, as release groups write it.
    public static func namesCommentary(_ name: String?) -> Bool {
        name?.range(of: "commentary", options: .caseInsensitive) != nil
    }
}
