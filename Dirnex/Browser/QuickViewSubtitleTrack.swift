import AppKit
import DirnexCore

/// One subtitle track of the movie on screen (PLAN.md §M45 ▸ Slice 4), as the header's menu names it:
/// "Russian · SubRip · Forced".
///
/// Every subtitle track of the file is listed, and only text ones show: a PGS track carries pictures,
/// which a later milestone reads, so it is named with "— can't show" and cannot be picked.
struct QuickViewSubtitleTrack: Equatable {
    /// The Matroska track's number, which the player shows by.
    let id: UInt64
    /// An ISO 639 code or a BCP 47 tag, or `nil` where the file names none.
    let language: String?
    /// "SubRip", "ASS", "PGS": the format, as players name it.
    let format: String
    let name: String?
    let canShow: Bool

    /// "Russian · SubRip · Forced": its language, format and name, as far as known.
    var line: String {
        let language = language.flatMap { QuickViewSoundTrack.languageName($0) }
        var parts = [language, format].compactMap(\.self)
        if let name, !name.isEmpty { parts.append(name) }
        return parts.joined(separator: " · ")
    }

    /// `line`, with "— can't show" after a track of pictures, as the menu lists it.
    var menuTitle: String {
        guard !canShow else { return line }
        return String(
            localized: "\(line) — can’t show",
            comment: "Quick View subtitle menu: a track of pictures, which Dirnex does not draw; %@ names the track."
        )
    }

    /// What the header's button says while it shows: its language, else its name, else its format.
    var title: String {
        if let language = language.flatMap({ QuickViewSoundTrack.languageName($0) }) { return language }
        if let name, !name.isEmpty { return name }
        return format
    }

    /// A Matroska file's subtitle tracks, in the file's order.
    static func tracks(of file: MatroskaFile) -> [Self] {
        file.tracks.filter { $0.kind == .subtitle }.map { track in
            QuickViewSubtitleTrack(
                id: track.number,
                language: track.language,
                format: formatName(track.codecID),
                name: track.name,
                canShow: track.showableSubtitleFormat != nil
            )
        }
    }

    /// The name players give a Matroska subtitle codec, or the ID after its `S_` for one not listed.
    static func formatName(_ codecID: String) -> String {
        switch codecID {
        case "S_TEXT/UTF8": "SubRip"
        case "S_TEXT/ASS": "ASS"
        case "S_TEXT/SSA": "SSA"
        case "S_TEXT/WEBVTT": "WebVTT"
        case "S_HDMV/PGS": "PGS"
        case "S_VOBSUB": "VobSub"
        case "S_DVBSUB": "DVB"
        default: codecID.hasPrefix("S_") ? String(codecID.dropFirst(2)) : codecID
        }
    }
}
