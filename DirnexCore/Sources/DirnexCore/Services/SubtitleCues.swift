import Foundation

/// One subtitle: its lines, or its picture, from when to when (PLAN.md §M45 ▸ Slices 4 and 8).
public struct SubtitleCue: Hashable, Sendable {
    /// When it shows, in nanoseconds of the file's clock.
    public let start: Int64
    /// When it goes, or `nil` when the file did not say: it then goes when the next cue of its track
    /// shows, as Matroska's specification reads a block with no duration, and after
    /// `SubtitleCueList.openEndLimit` at most.
    public let end: Int64?
    public let lines: [[SubtitleRun]]
    /// What a PGS track shows in place of lines, which are then none.
    public let picture: SubtitlePicture?

    public init(start: Int64, end: Int64?, lines: [[SubtitleRun]]) {
        self.start = start
        self.end = end
        self.lines = lines
        picture = nil
    }

    /// A PGS track's picture, which shows until the track's next display set.
    public init(start: Int64, picture: SubtitlePicture) {
        self.start = start
        end = nil
        lines = []
        self.picture = picture
    }

    /// The cue a text packet of `format` carries, or `nil` for one with no text to show: an empty block,
    /// one of tags alone, or a PGS one (`PGSSubtitles`). Matroska's text tracks are UTF-8, and a byte that
    /// is not reads as U+FFFD rather than losing the cue.
    public init?(_ packet: MediaPacket, format: SubtitleFormat) {
        // swiftlint:disable:next optional_data_string_conversion
        let lines = SubtitleText.lines(String(decoding: packet.data, as: UTF8.self), format: format)
        guard !lines.isEmpty else { return nil }
        self.init(
            start: packet.time,
            end: packet.duration.map { packet.time &+ $0 },
            lines: lines
        )
    }
}

/// The cues of one subtitle track as far as they have been read, in the order they show (PLAN.md §M45
/// ▸ Slice 4).
///
/// The player reads a track's cues with the clusters its picture and sound come from, so they arrive a
/// second or two ahead of the clock, and again after a seek back over them. A list keeps every one it
/// has been given, once, so a seek back finds them already there and a track picked mid-film shows
/// what was read before the pick.
public struct SubtitleCueList: Equatable, Sendable {
    public private(set) var cues: [SubtitleCue] = []
    /// The longest any cue here shows, which bounds how far back `showing(at:)` looks.
    private var longest: Int64 = 0

    /// How long a cue with no end shows at most, when no cue follows it.
    public static let openEndLimit: Int64 = 5_000_000_000

    public init() {}

    /// Put `cue` in its place, after any that start when it does; nothing when the same cue is here
    /// already. Returns whether it was added.
    @discardableResult
    public mutating func insert(_ cue: SubtitleCue) -> Bool {
        var place = firstIndex(startingAfter: cue.start - 1)
        while place < cues.count, cues[place].start == cue.start {
            if cues[place] == cue { return false }
            place += 1
        }
        cues.insert(cue, at: place)
        longest = max(longest, cue.end.map { $0 - cue.start } ?? Self.openEndLimit)
        return true
    }

    /// The cues showing at `time`, in the order they start.
    public func showing(at time: Int64) -> [SubtitleCue] {
        let after = firstIndex(startingAfter: time)
        var found: [SubtitleCue] = []
        var index = after - 1
        while index >= 0, cues[index].start >= time &- longest {
            if end(of: index) > time { found.append(cues[index]) }
            index -= 1
        }
        return found.reversed()
    }

    /// When the cue at `index` goes: its own end, or the next later cue's start and the open limit.
    private func end(of index: Int) -> Int64 {
        let cue = cues[index]
        if let end = cue.end { return end }
        let limit = cue.start &+ Self.openEndLimit
        let next = cues[(index + 1)...].first { $0.start > cue.start }?.start
        return next.map { min($0, limit) } ?? limit
    }

    /// The index of the first cue starting after `time`, or the count when none does.
    private func firstIndex(startingAfter time: Int64) -> Int {
        var low = 0
        var high = cues.count
        while low < high {
            let middle = (low + high) / 2
            if cues[middle].start > time { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

/// A subtitle track a choice is made among: Matroska's text tracks, and an MP4's.
public protocol SubtitleCandidate {
    /// An ISO 639 code or a BCP 47 tag, or `nil` where the file names none.
    var subtitleLanguage: String? { get }
    /// Whether it carries only the lines a viewer needs whatever they hear (signs, a foreign tongue
    /// in the film), by its flag or its name.
    var isForcedSubtitle: Bool { get }
    /// Whether it describes the sound as well, for viewers who cannot hear it.
    var isHearingImpairedSubtitle: Bool { get }
    /// Whether it carries a commentary's lines rather than the film's.
    var isCommentarySubtitle: Bool { get }
    /// Whether its name says it carries every line (`SubtitleChoice.namesFull`).
    var isNamedFullSubtitle: Bool { get }
    /// Whether it carries pictures of its lines rather than their text, as PGS does.
    var isPictureSubtitle: Bool { get }
    var isDefault: Bool { get }
    /// The track's own name, or `nil`.
    var name: String? { get }
}

extension SubtitleCandidate {
    public var subtitleKind: SubtitleKind {
        if isForcedSubtitle { return .forced }
        return isHearingImpairedSubtitle ? .hearingImpaired : .full
    }
}

/// Which subtitle shows when a file opens, and which the key steps to (PLAN.md §M45 ▸ Slices 4 and 9).
public enum SubtitleChoice {
    /// The track that shows as `tracks`' file opens, or `nil` for none: `picked` is what the viewer last
    /// picked, `sound` the language playing, and `language` the app's (Oleg, 2026-12-12).
    ///
    /// - **Off, once picked, holds**: no track shows until one is picked again.
    /// - Otherwise the film's own lines show in the language picked, else in the app's: a full track
    ///   before one for the hard of hearing, or the other way round once that is what was picked.
    /// - **A forced track** shows when it is what was picked, in its language, and stands in for the
    ///   lines above when the file has none of them. It is then the one that goes with the sound: forced
    ///   lines translate what the sound leaves foreign, so the ones for a dub are in the dub's language.
    ///   With the sound's language unknown, it is the one in the app's.
    /// - **Text goes before pictures** (PGS) of the same kind and language, and pictures first once such a
    ///   track is what was picked: text is drawn sharp at any size, and VoiceOver reads it.
    /// - A commentary's lines wait for the menu or the key.
    public static func atOpen<Track: SubtitleCandidate>(
        _ tracks: [Track],
        picked: SubtitlePick? = nil,
        sound: String?,
        language: String?
    ) -> Track? {
        if picked == .off { return nil }
        let tracks = tracks.filter { !$0.isCommentarySubtitle }
        var prefersPictures = false
        if case let .track(_, _, _, isPicture) = picked { prefersPictures = isPicture }
        func track(_ kind: SubtitleKind, in language: String?, named name: String? = nil) -> Track? {
            let alike = tracks.filter {
                $0.subtitleKind == kind
                    && MediaLanguage.primary($0.subtitleLanguage) == MediaLanguage.primary(language)
            }
            let preferred = alike.filter { $0.isPictureSubtitle == prefersPictures }
            return best(of: preferred.isEmpty ? alike : preferred, named: name)
        }
        let isAppLanguageKnown = MediaLanguage.primary(language) != nil
        if case .track(let language, .forced, let name, _) = picked {
            if let found = track(.forced, in: language, named: name) { return found }
        } else {
            var kinds = [SubtitleKind.full, .hearingImpaired]
            if case let .track(language, kind, name, _) = picked {
                if kind == .hearingImpaired { kinds.reverse() }
                for kind in kinds {
                    if let found = track(kind, in: language, named: name) { return found }
                }
            }
            for kind in kinds where isAppLanguageKnown {
                if let found = track(kind, in: language) { return found }
            }
        }
        if MediaLanguage.primary(sound) != nil { return track(.forced, in: sound) }
        return isAppLanguageKnown ? track(.forced, in: language) : nil
    }

    /// The one of `tracks`, alike in kind and language, to show: the one of the name picked, else one named
    /// full, else the file's default, else the first.
    ///
    /// "Full" in the name goes before the flag, since a file can mark a track of its songs or signs alone as
    /// the default, beside one named "полные". Two of the 440 films with text tracks on this Mac and its
    /// shares do (read 2026-12-12), and the name changes the choice in three more.
    private static func best<Track: SubtitleCandidate>(
        of tracks: [Track],
        named picked: String?
    ) -> Track? {
        tracks.first { MediaTrackPicks.isNamed($0.name, picked) }
            ?? tracks.first(where: \.isNamedFullSubtitle)
            ?? tracks.first(where: \.isDefault) ?? tracks.first
    }

    /// What ⌥⌘T steps to after `current` among `tracks`, in the file's order: the next, then none
    /// (`nil`) after the last, then the first again.
    public static func next<ID: Equatable>(after current: ID?, in tracks: [ID]) -> ID? {
        guard let current, let index = tracks.firstIndex(of: current) else { return tracks.first }
        return index + 1 < tracks.count ? tracks[index + 1] : nil
    }

    /// Whether a track's name says it is forced. Most files say it no other way: of the 1 931 text
    /// tracks on this Mac and its shares (read 2026-12-11), 68 set `FlagForced` and 416 are named
    /// "Forced", "Русский (Forced)" or "English [Forced]". English alone, as release groups write it,
    /// and as `MediaSoundChoice.namesCommentary` reads a commentary.
    public static func namesForced(_ name: String?) -> Bool {
        name?.range(of: "forced", options: .caseInsensitive) != nil
    }

    /// Whether a track's name says it is for the hard of hearing: "SDH", "English [SDH]", as 244 of
    /// those tracks are named, where `FlagHearingImpaired` is a late addition to the format.
    public static func namesHearingImpaired(_ name: String?) -> Bool {
        name?.range(of: "sdh", options: .caseInsensitive) != nil
    }

    /// Whether a track's name says it carries every line: "Full", "Rus (Full)", "русские, полные". 253 of
    /// those tracks say so, 21 of them in Russian, and no flag does.
    public static func namesFull(_ name: String?) -> Bool {
        ["full", "полн"].contains { name?.range(of: $0, options: .caseInsensitive) != nil }
    }
}

extension MatroskaTrack: SubtitleCandidate {
    public var subtitleLanguage: String? { language }
    public var isForcedSubtitle: Bool { isForced || SubtitleChoice.namesForced(name) }
    public var isHearingImpairedSubtitle: Bool {
        isHearingImpaired || SubtitleChoice.namesHearingImpaired(name)
    }

    public var isCommentarySubtitle: Bool { isCommentary || MediaSoundChoice.namesCommentary(name) }
    public var isNamedFullSubtitle: Bool { SubtitleChoice.namesFull(name) }
    public var isPictureSubtitle: Bool { SubtitleFormat(matroskaCodecID: codecID) == .pgs }

    /// The format of a subtitle track the core can show, or `nil`: it is text or PGS, enabled, and stored
    /// in a way the reader undoes. No text track on this Mac or its shares is compressed; mkvmerge
    /// compresses PGS with zlib.
    public var showableSubtitleFormat: SubtitleFormat? {
        guard kind == .subtitle, isEnabled, frameEncoding.isReadable else { return nil }
        return SubtitleFormat(matroskaCodecID: codecID)
    }
}
