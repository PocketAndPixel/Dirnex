import Foundation

extension MP4Track: SubtitleCandidate {
    public var subtitleLanguage: String? { language }
    public var isForcedSubtitle: Bool { isForced || SubtitleChoice.namesForced(name) }
    public var isHearingImpairedSubtitle: Bool { SubtitleChoice.namesHearingImpaired(name) }
    public var isCommentarySubtitle: Bool { MediaSoundChoice.namesCommentary(name) }
    public var isNamedFullSubtitle: Bool { SubtitleChoice.namesFull(name) }
    public var isPictureSubtitle: Bool { false }
    public var isDefault: Bool { isEnabled }

    /// Whether it is a subtitle track the core reads: text, in a format of `MP4TimedText`'s, with lines
    /// in the file. WebVTT and TTML in an MP4, and broadcast captions, are left to AVFoundation.
    public var isShowableSubtitle: Bool {
        kind == .text && (format == "tx3g" || format == "text") && !samples.samples.isEmpty
    }
}

extension MP4File {
    /// The subtitle tracks the core reads, in the file's order.
    public var subtitles: [MP4Track] { tracks.filter(\.isShowableSubtitle) }
}

/// Reads a subtitle track's lines as their time comes (PLAN.md §M45 ▸ Slice 7).
///
/// Each read asks for a stretch of the film, and reads only the lines of it not read before. A line is
/// some thirty bytes at a place of its own between pictures, about 10 ms over Oleg's share, so a film's
/// 1 000 to 3 000 lines are never read ahead of need.
public struct MP4SubtitleReader: Sendable {
    private let track: MP4Track
    private let source: any RandomAccessByteSource
    private var read: IndexSet = []

    /// The most of one line read. The largest in the four films is 237 bytes.
    private static let sampleLimit = 64 * 1024

    public init(file: MP4File, track: MP4Track) {
        source = file.source
        self.track = track
    }

    /// The cues showing from `start` up to `end`, in nanoseconds, that were not read before. A gap gives
    /// none, and neither does a line that cannot be read, which is not tried again.
    public mutating func cues(from start: Int64, to end: Int64) -> [SubtitleCue] {
        let wanted = track.samples.indices(showingFrom: start, to: end)
        guard !wanted.isEmpty else { return [] }
        var cues: [SubtitleCue] = []
        for index in IndexSet(integersIn: wanted).subtracting(read) {
            let sample = track.samples.samples[index]
            // The length alone is a gap, and costs no read.
            guard sample.size > 2, sample.size <= Self.sampleLimit,
                  let data = try? source.read(at: sample.offset, count: sample.size),
                  data.count == sample.size
            else { continue }
            let lines = MP4TimedText.lines(data)
            guard !lines.isEmpty else { continue }
            cues.append(SubtitleCue(start: sample.start, end: sample.end, lines: lines))
        }
        read.insert(integersIn: wanted)
        return cues
    }
}
