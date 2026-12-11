import Foundation

/// One subtitle: its lines, from when to when (PLAN.md §M45 ▸ Slice 4).
public struct SubtitleCue: Hashable, Sendable {
    /// When it shows, in nanoseconds of the file's clock.
    public let start: Int64
    /// When it goes, or `nil` when the file did not say: it then goes when the next cue of its track
    /// shows, as Matroska's specification reads a block with no duration, and after
    /// `SubtitleCueList.openEndLimit` at most.
    public let end: Int64?
    public let lines: [[SubtitleRun]]

    public init(start: Int64, end: Int64?, lines: [[SubtitleRun]]) {
        self.start = start
        self.end = end
        self.lines = lines
    }

    /// The cue a subtitle packet of `format` carries, or `nil` for one with no text to show: an empty
    /// block, or one of tags alone. Matroska's text tracks are UTF-8, and a byte that is not reads as
    /// U+FFFD rather than losing the cue.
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

/// A subtitle track a choice is made among: Matroska's text tracks.
public protocol SubtitleCandidate {
    /// An ISO 639 code or a BCP 47 tag, or `nil` where the file names none.
    var subtitleLanguage: String? { get }
    /// Whether it carries only the lines a viewer needs whatever they hear (signs, a foreign tongue
    /// in the film), by its flag or its name.
    var isForcedSubtitle: Bool { get }
    /// Whether it describes the sound as well, for viewers who cannot hear it.
    var isHearingImpairedSubtitle: Bool { get }
    var isDefault: Bool { get }
}

/// Which subtitle shows when a file opens, and which the key steps to (PLAN.md §M45 ▸ Slice 4).
public enum SubtitleChoice {
    /// The track that shows as `tracks`' file opens with the sound in `sound`, `language` being the
    /// app's (Oleg, 2026-12-10), or `nil` for none.
    ///
    /// - When the sound is not in the app's language, the app's language's subtitles show: a track in
    ///   it that is not forced, one not for the hard of hearing first, the file's default first among
    ///   equals.
    /// - Otherwise the file's forced track shows, the one that goes with the sound: forced lines
    ///   translate what the sound leaves foreign, so the ones for a dub are in the dub's language. With
    ///   the sound's language unknown, the forced track in the app's language shows.
    /// - Anything else waits for the menu or the key.
    public static func atOpen<Track: SubtitleCandidate>(
        _ tracks: [Track],
        sound: String?,
        language: String?
    ) -> Track? {
        let soundKnown = MediaLanguage.primary(sound) != nil
        let isForeign = soundKnown && MediaLanguage.primary(language) != nil
            && !MediaLanguage.matches(sound, language)
        if isForeign {
            let full = tracks.filter {
                !$0.isForcedSubtitle && MediaLanguage.matches($0.subtitleLanguage, language)
            }
            let plain = full.filter { !$0.isHearingImpairedSubtitle }
            for group in [plain, full] where !group.isEmpty {
                return group.first(where: \.isDefault) ?? group.first
            }
        }
        let forcedLanguage = soundKnown ? sound : language
        let forced = tracks.filter {
            $0.isForcedSubtitle && MediaLanguage.matches($0.subtitleLanguage, forcedLanguage)
        }
        return forced.first(where: \.isDefault) ?? forced.first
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
}

extension MatroskaTrack: SubtitleCandidate {
    public var subtitleLanguage: String? { language }
    public var isForcedSubtitle: Bool { isForced || SubtitleChoice.namesForced(name) }
    public var isHearingImpairedSubtitle: Bool {
        isHearingImpaired || SubtitleChoice.namesHearingImpaired(name)
    }

    /// The format of a subtitle track the core can show, or `nil`: it is text, enabled, and stored in
    /// a way the reader undoes. No text track on this Mac or its shares is compressed; mkvmerge
    /// compresses PGS.
    public var showableSubtitleFormat: SubtitleFormat? {
        guard kind == .subtitle, isEnabled, frameEncoding.isReadable else { return nil }
        return SubtitleFormat(matroskaCodecID: codecID)
    }
}
