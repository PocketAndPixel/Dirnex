import Foundation
import Testing

@testable import DirnexCore

/// Which display set of a PGS track shows (PLAN.md §M45 ▸ Slice 8): by the file's order, whatever the
/// blocks a muxer cut the sets into, and from where reading started.
@Suite("PGS subtitles")
struct PGSSubtitlesTests {
    private static let second: Int64 = 1_000_000_000

    /// A track of whole sets: a line at each time, told apart by where it is, or a clear.
    private static func subtitles(_ sets: [(Int64, line: Int?)]) -> PGSSubtitles {
        var subtitles = PGSSubtitles()
        for (number, set) in sets.enumerated() {
            subtitles.append(
                PGS.packet(set.line.map { PGS.line(number, at: $0) } ?? PGS.clear(number), at: set.0)
            )
        }
        return subtitles
    }

    /// Where the line showing at `time` is, which tells it from the others.
    private func line(_ subtitles: PGSSubtitles, _ time: Int64) -> Int? {
        subtitles.cue(at: time)?.picture?.parts.first?.x
    }

    @Test("a set shows from its time to the next one's, and a clear shows nothing")
    func showing() throws {
        let subtitles = Self.subtitles([(10, 1), (20, nil), (30, 2), (40, 3)])
        #expect([9, 10, 19, 20, 29, 30, 39, 40, 1_000_000].map { line(subtitles, $0) }
            == [nil, 1, 1, nil, nil, 2, 2, 3, 3])
        let cue = try #require(subtitles.cue(at: 35))
        #expect(cue.start == 30)
        #expect(cue.end == nil)
        #expect(cue.lines.isEmpty)
        #expect(subtitles.showing(at: 20) == nil)
        #expect(subtitles.showing(at: 30) == subtitles.showing(at: 39))
        #expect(subtitles.showing(at: 39) != subtitles.showing(at: 40))
        #expect(PGSSubtitles().cue(at: 5) == nil)
    }

    /// mkvmerge 6.8's layout: the composition's block has the time the set shows at, and the others have
    /// the earlier times they are to be decoded at, or, for a clear's end, the line's.
    @Test("a set in a block for each segment shows once its end is read, at its composition's time")
    func segmentBlocks() {
        var subtitles = PGSSubtitles()
        for (index, segment) in PGS.line(at: 7).enumerated() {
            #expect(line(subtitles, 500) == nil, "before segment \(index)")
            subtitles.append(PGS.packet([segment], at: index == 0 ? 100 : 90 - Int64(index)))
        }
        #expect(line(subtitles, 99) == nil)
        #expect(line(subtitles, 100) == 7)
        for segment in PGS.clear(1) {
            subtitles.append(PGS.packet([segment], at: segment == PGS.end ? 100 : 200))
        }
        #expect(line(subtitles, 199) == 7)
        #expect(line(subtitles, 200) == nil)
    }

    @Test("sets go by the file's order: a time that steps back, and a clear stamped far too late")
    func fileOrder() {
        #expect(line(Self.subtitles([(100, 1), (90, nil), (95, 2)]), 100) == 2)
        let late = Self.subtitles([(10, 1), (1_000_000, nil), (20, 2), (30, nil), (40, 3)])
        #expect([10, 20, 30, 40, 2_000_000].map { line(late, $0) } == [1, 2, nil, 3, 3])
    }

    @Test("two sets of one time are told apart by their numbers")
    func sameTime() {
        var subtitles = Self.subtitles([(10, 1)])
        let first = subtitles.showing(at: 10)
        subtitles.append(PGS.packet(PGS.line(1, at: 2), at: 10))
        #expect(subtitles.showing(at: 10) != first)
        #expect(line(subtitles, 10) == 2)
    }

    @Test("a normal set takes the palette and objects its epoch sent, and a new epoch drops them")
    func epochs() {
        let moved = PGS.composition(1, state: PGS.normal, showing: [PGS.Placed(x: 8)])
        var subtitles = Self.subtitles([(10, 1)])
        subtitles.append(PGS.packet([moved, PGS.end], at: 20))
        #expect(line(subtitles, 20) == 8)
        // A new epoch that sends nothing of its own has nothing to show.
        subtitles.append(
            PGS.packet([PGS.composition(2, showing: [PGS.Placed(x: 9)]), PGS.end], at: 30)
        )
        #expect(line(subtitles, 30) == nil)
        #expect(subtitles.showing(at: 30) != nil, "a set that shows, though not here")
    }

    @Test("what the clock has passed is dropped, but the epoch of the set showing")
    func forget() {
        var subtitles = Self.subtitles([(10, 1), (20, nil), (30, 2)])
        subtitles.append(
            PGS.packet(
                [PGS.composition(3, state: PGS.normal, showing: [PGS.Placed(x: 5)]), PGS.end],
                at: 40
            )
        )
        subtitles.append(PGS.packet(PGS.line(4, at: 6), at: 50))
        subtitles.forget(before: 5)
        #expect(subtitles.count == 5, "nothing shows yet, so nothing is over")
        subtitles.forget(before: 45)
        #expect(subtitles.count == 3)
        #expect([29, 30, 45, 50].map { line(subtitles, $0) } == [nil, 2, 5, 6])
        subtitles.forget(before: 60)
        #expect(subtitles.count == 1)
        subtitles.removeAll()
        #expect(line(subtitles, 60) == nil)
    }

    @Test(
        "what shows is known once a set that is whole has come due: a clear, or one with its epoch"
    )
    func known() {
        #expect(!PGSSubtitles().isKnown(at: 10))
        #expect(!Self.subtitles([(20, 1)]).isKnown(at: 10))
        #expect(Self.subtitles([(20, 1)]).isKnown(at: 20))
        #expect(Self.subtitles([(20, nil)]).isKnown(at: 20))
        var moved = PGSSubtitles()
        moved.append(
            PGS.packet([PGS.composition(state: PGS.normal, showing: [PGS.Placed()])], at: 5)
        )
        #expect(!moved.isKnown(at: 5), "its end is not read")
        moved.append(PGS.packet([PGS.end], at: 5))
        #expect(!moved.isKnown(at: 5), "its epoch began before")
        moved.prepend([PGS.packet(PGS.line(at: 3), at: 1)])
        #expect(moved.isKnown(at: 5))
        #expect(line(moved, 5) == 0)
        #expect(line(moved, 4) == 3)
    }

    @Test("a set a cluster ends in the middle of is made whole by the cluster before")
    func splitSet() {
        let segments = PGS.line(at: 4)
        for cut in 1..<segments.count {
            var subtitles = PGSSubtitles()
            for segment in segments[cut...] { subtitles.append(PGS.packet([segment], at: 60)) }
            subtitles.append(PGS.packet(PGS.clear(1), at: 100))
            #expect(!subtitles.isKnown(at: 80), "cut before segment \(cut)")
            subtitles.prepend(segments[..<cut].map { PGS.packet([$0], at: 70) })
            #expect([69, 70, 99, 100].map { line(subtitles, $0) } == [nil, 4, 4, nil])
            #expect(subtitles.count == 2)
        }
    }

    @Test("earlier clusters go before one another, and an empty one changes nothing")
    func prependTwice() {
        var subtitles = Self.subtitles([(50, 5)])
        subtitles.prepend([PGS.packet(PGS.line(at: 4), at: 40)])
        subtitles.prepend([])
        subtitles.prepend([PGS.packet(PGS.line(at: 3), at: 30)])
        #expect([29, 30, 40, 50].map { line(subtitles, $0) } == [nil, 3, 4, 5])
    }

    @Test("segments with no composition of their own change nothing that shows")
    func orphans() {
        var subtitles = Self.subtitles([(10, 1), (20, nil)])
        subtitles.append(PGS.packet([PGS.end], at: 30))
        #expect(line(subtitles, 30) == nil)
        subtitles.append(PGS.packet(PGS.line(2, at: 2), at: 40))
        // What is left of a set that lost its composition, with an object of the one showing.
        subtitles.append(
            PGS.packet([PGS.object(size: (1, 1), [1]), PGS.end], at: 50)
        )
        #expect(subtitles.cue(at: 50)?.picture?.parts.first?.width == 2)
        #expect(subtitles.count == 3)
    }
}
