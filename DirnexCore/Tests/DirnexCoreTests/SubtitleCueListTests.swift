import Foundation
import Testing

@testable import DirnexCore

/// Cues kept as they are read, once each, and found by time (PLAN.md §M45 ▸ Slice 4).
@Suite("Subtitle cues")
struct SubtitleCueListTests {
    private static let second: Int64 = 1_000_000_000

    private func cue(_ start: Double, _ end: Double?, _ text: String) -> SubtitleCue {
        SubtitleCue(
            start: Int64(start * Double(Self.second)),
            end: end.map { Int64($0 * Double(Self.second)) },
            lines: [[SubtitleRun(text)]]
        )
    }

    private func texts(_ list: SubtitleCueList, at seconds: Double) -> [String] {
        list.showing(at: Int64(seconds * Double(Self.second))).map { $0.lines[0][0].text }
    }

    @Test("a cue shows from its start until its end, not at its end")
    func span() {
        var list = SubtitleCueList()
        list.insert(cue(1, 3, "a"))
        #expect(texts(list, at: 0.999).isEmpty)
        #expect(texts(list, at: 1) == ["a"])
        #expect(texts(list, at: 2.999) == ["a"])
        #expect(texts(list, at: 3).isEmpty)
    }

    @Test("cues that overlap show together, in the order they start, whatever order they came in")
    func overlap() {
        var list = SubtitleCueList()
        list.insert(cue(2, 5, "sign"))
        list.insert(cue(1.5, 3, "dialogue"))
        list.insert(cue(0, 60, "long"))
        list.insert(cue(4, 4.5, "late"))
        #expect(texts(list, at: 2.5) == ["long", "dialogue", "sign"])
        #expect(texts(list, at: 4.2) == ["long", "sign", "late"])
        #expect(list.cues.map(\.start) == list.cues.map(\.start).sorted())
    }

    @Test("a cue read again after a seek back is kept once; another at the same start is kept too")
    func duplicates() {
        var list = SubtitleCueList()
        let added = [cue(1, 2, "a"), cue(1, 2, "a"), cue(1, 2, "b"), cue(1, 3, "a")].map { list.insert(
            $0
        ) }
        #expect(added == [true, false, true, true])
        #expect(list.cues.count == 3)
        #expect(texts(list, at: 1.5) == ["a", "b", "a"])
    }

    @Test("a cue with no end goes when the next starts, and after five seconds with none after it")
    func openEnded() {
        var list = SubtitleCueList()
        list.insert(cue(1, nil, "open"))
        #expect(texts(list, at: 5.9) == ["open"])
        #expect(texts(list, at: 6).isEmpty)
        list.insert(cue(3, 4, "next"))
        #expect(texts(list, at: 2.9) == ["open"])
        #expect(texts(list, at: 3) == ["next"])
    }

    @Test(
        "a cue of a packet: its time, its time plus its duration, its parsed lines; none for no text"
    )
    func fromPacket() throws {
        func packet(_ text: String, duration: Int64?) -> MediaPacket {
            MediaPacket(
                track: 3, time: 1_500_000_000, duration: duration, data: Data(text.utf8),
                isKeyframe: true, frameCount: nil, isPreroll: false
            )
        }
        let cue = try #require(
            SubtitleCue(packet("<i>a</i>\nb", duration: 2_000_000_000), format: .subRip)
        )
        #expect(cue.start == 1_500_000_000)
        #expect(cue.end == 3_500_000_000)
        #expect(cue.lines == [[SubtitleRun("a", .italic)], [SubtitleRun("b")]])
        #expect(SubtitleCue(packet("x", duration: nil), format: .subRip)?.end == nil)
        #expect(SubtitleCue(packet("  \r\n", duration: 1), format: .subRip) == nil)
        #expect(SubtitleCue(packet("0,0,Default,,0,0,0,,{\\an8}", duration: 1), format: .ass) == nil)
    }
}
