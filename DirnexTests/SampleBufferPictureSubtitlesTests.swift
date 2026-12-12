import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The PGS sets the player's feed holds (PLAN.md §M45 ▸ Slice 8), with a demuxer made up for each test:
/// what is answered before reading has come to the clock, and the look back for a line that began before.
@Suite("Sample buffer picture subtitles")
struct SampleBufferPictureSubtitlesTests {
    /// A demuxer that has read `read`, with `earlier` before where reading started, a cluster a call.
    private struct Scripted: MediaDemuxing {
        var read: [MediaPacket] = []
        var earlier: [[MediaPacket]] = []
        /// How many clusters were looked back to.
        var looked = 0

        mutating func next(track _: UInt64) -> MediaPacket? { nil }
        mutating func seek(to _: Int64, keyTrack _: UInt64?) {}

        mutating func takeRead(track: UInt64) -> [MediaPacket] {
            defer { read.removeAll { $0.track == track } }
            return read.filter { $0.track == track }
        }

        mutating func readEarlier(track: UInt64) -> [MediaPacket]? {
            guard !earlier.isEmpty else { return nil }
            looked += 1
            return earlier.removeFirst().filter { $0.track == track }
        }
    }

    private static func packet(_ segments: [[UInt8]], at time: Int64) -> MediaPacket {
        MediaPacket(
            track: 2,
            time: time,
            duration: nil,
            data: Data(segments.flatMap(\.self)),
            isKeyframe: true,
            frameCount: nil,
            isPreroll: false
        )
    }

    /// The set that shows a box at `x` from `time`.
    private static func shown(at x: Int, from time: Int64) -> MediaPacket {
        let picture = MatroskaFixtures.Picture(start: 0, end: 1, x: x)
        return packet(MatroskaFixtures.segments(showing: picture, number: x), at: time)
    }

    /// The set that moves the box sent before to `x` at `time`.
    private static func moved(to x: Int, at time: Int64) -> MediaPacket {
        let picture = MatroskaFixtures.Picture(start: 0, end: 1, x: x)
        return packet(
            [MatroskaFixtures.placed(picture, number: x, afresh: false), MatroskaFixtures.end],
            at: time
        )
    }

    /// Where the box showing at `time` is; `nil` while that is not known, and empty for a clear screen.
    private func places(_ subtitles: SampleBufferPictureSubtitles, _ time: Int64) -> [Int]? {
        subtitles.cues(track: 2, at: time)?.compactMap(\.picture).flatMap(\.parts).map(\.x)
    }

    private func looked(_ demuxer: any MediaDemuxing) -> Int? {
        (demuxer as? Scripted)?.looked
    }

    @Test(
        "nothing is answered for a time reading has not come to, nor after a seek until it has again"
    )
    func notReadYet() {
        var demuxer: any MediaDemuxing = Scripted(read: [Self.shown(at: 1, from: 10)])
        let subtitles = SampleBufferPictureSubtitles(tracks: [2])
        #expect(places(subtitles, 10) == nil)
        subtitles.collect(from: &demuxer, readTo: 20, at: 0)
        #expect(places(subtitles, 5) == [])
        #expect(places(subtitles, 10) == [1])
        #expect(places(subtitles, 20) == [1])
        #expect(places(subtitles, 21) == nil)
        subtitles.restart()
        #expect(places(subtitles, 10) == nil)
        subtitles.collect(from: &demuxer, readTo: nil, at: 10)
        #expect(places(subtitles, 10) == nil)
        subtitles.collect(from: &demuxer, readTo: 20, at: 10)
        #expect(places(subtitles, 10) == [], "the set went with the seek")
    }

    @Test("the clusters before are read for the track showing until its line is found, once a seek")
    func lookBack() {
        let scripted = Scripted(
            earlier: [[], [Self.shown(at: 3, from: 5)], [Self.shown(at: 1, from: 1)]]
        )
        var demuxer: any MediaDemuxing = scripted
        let subtitles = SampleBufferPictureSubtitles(tracks: [2])
        subtitles.collect(from: &demuxer, readTo: 30, at: 20)
        #expect(places(subtitles, 20) == [], "no track shows")
        subtitles.show(9, at: 20, from: &demuxer)
        #expect(looked(demuxer) == 0, "nor does one of text look back")
        subtitles.show(2, at: 20, from: &demuxer)
        #expect(looked(demuxer) == 2)
        #expect(places(subtitles, 20) == [3])
        subtitles.restart()
        demuxer = scripted
        // Not before reading has come to the clock, since it may find the line itself.
        subtitles.collect(from: &demuxer, readTo: 10, at: 20)
        #expect(looked(demuxer) == 0)
        subtitles.collect(from: &demuxer, readTo: 20, at: 20)
        #expect(looked(demuxer) == 2)
        #expect(places(subtitles, 20) == [3])
        subtitles.collect(from: &demuxer, readTo: 40, at: 30)
        #expect(looked(demuxer) == 2)
    }

    @Test("it gives up after a few clusters, and takes none for a line reading found")
    func lookBackLimit() {
        var demuxer: any MediaDemuxing = Scripted(earlier: Array(repeating: [], count: 20))
        let subtitles = SampleBufferPictureSubtitles(tracks: [2])
        subtitles.show(2, at: 0, from: &demuxer)
        #expect(looked(demuxer) == SampleBufferPictureSubtitles.lookBackLimit)
        subtitles.collect(from: &demuxer, readTo: 20, at: 10)
        #expect(
            looked(demuxer) == SampleBufferPictureSubtitles.lookBackLimit,
            "nor again as it reads"
        )
        demuxer = Scripted(read: [Self.shown(at: 4, from: 5)], earlier: [[]])
        subtitles.restart()
        subtitles.collect(from: &demuxer, readTo: 20, at: 10)
        #expect(looked(demuxer) == 0)
        #expect(places(subtitles, 10) == [4])
    }

    @Test("a set that lacked what its epoch sent is drawn again once a cluster before brings it")
    func completed() {
        var demuxer: any MediaDemuxing = Scripted(
            read: [Self.moved(to: 8, at: 10)],
            earlier: [[Self.shown(at: 1, from: 2)]]
        )
        let subtitles = SampleBufferPictureSubtitles(tracks: [2])
        subtitles.collect(from: &demuxer, readTo: 20, at: 10)
        #expect(places(subtitles, 10) == [], "its object is not here")
        subtitles.show(2, at: 10, from: &demuxer)
        #expect(places(subtitles, 10) == [8])
    }

    @Test("what the clock has passed is let go as the film is read")
    func forgotten() {
        var demuxer: any MediaDemuxing = Scripted(
            read: (1...9).map { Self.shown(at: $0, from: Int64($0)) }
        )
        let subtitles = SampleBufferPictureSubtitles(tracks: [2])
        subtitles.collect(from: &demuxer, readTo: 9, at: 0)
        #expect(subtitles.count(track: 2) == 9)
        subtitles.collect(from: &demuxer, readTo: 9, at: 7)
        #expect(subtitles.count(track: 2) == 3)
        #expect(places(subtitles, 7) == [7])
    }
}
