import AppKit
import DirnexCore

/// One subtitle track of the movie on screen (PLAN.md §M45 ▸ Slice 4), as the header's menu names it:
/// "Russian · SubRip · Forced".
///
/// Every subtitle track of a Matroska file is listed. Text ones show, and PGS ones, which carry pictures
/// (§M45 ▸ Slice 8); one the core does not read, VobSub's among them, is named with "— can't show" and
/// cannot be picked. Of an MP4's or a MOV's, the text tracks the core reads are (§M45 ▸ Slice 7).
struct QuickViewSubtitleTrack: Equatable {
    /// The Matroska track's number, or the MP4 track's ID, which the player shows by.
    let id: UInt64
    /// An ISO 639 code or a BCP 47 tag, or `nil` where the file names none.
    let language: String?
    /// "SubRip", "ASS", "PGS", "Timed Text": the format, as players name it.
    let format: String
    let name: String?
    /// What it carries, which a pick of it is remembered by.
    let kind: SubtitleKind
    /// Whether it carries pictures, as PGS does, which a pick of it is remembered by too.
    var isPicture = false
    let canShow: Bool

    /// "Russian · SubRip · Forced": its language, format and name, as far as known.
    var line: String {
        let language = language.flatMap { QuickViewSoundTrack.languageName($0) }
        var parts = [language, format].compactMap(\.self)
        if let name, !name.isEmpty { parts.append(name) }
        return parts.joined(separator: " · ")
    }

    /// `line`, with "— can't show" after a track the core does not read, as the menu lists it.
    var menuTitle: String {
        guard !canShow else { return line }
        return String(
            localized: "\(line) — can’t show",
            comment: "Quick View subtitle menu: a track in a format Dirnex does not read; %@ names the track."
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
                kind: track.subtitleKind,
                isPicture: track.isPictureSubtitle,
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

extension QuickViewSubtitleTrack {
    /// A text track of an MP4 or a MOV, whose formats are 3GPP's Timed Text and QuickTime's older one.
    init(mp4 track: MP4Track) {
        self.init(
            id: UInt64(track.id),
            language: track.language,
            format: track.format == "text" ? "QuickTime Text" : "Timed Text",
            name: track.name,
            kind: track.subtitleKind,
            canShow: true
        )
    }
}
