import Foundation
import Testing
@testable import DirnexCore

@Suite("Decoded pictures put back in showing order")
struct DecodedPictureOrderTests {
    /// The first 24 pictures of an x265 episode, in file order, in milliseconds: a picture decoded
    /// fourteen places ahead of where it is shown.
    static let episode: [Int64] = [
        0, 292, 167, 42, 83, 125, 209, 250, 918, 626, 334, 375,
        417, 459, 500, 542, 584, 667, 709, 751, 792, 834, 876, 1627
    ]

    static func packet(_ time: Int64, preroll: Bool = false) -> MediaPacket {
        MediaPacket(
            track: 1,
            time: time,
            duration: 41,
            data: Data([0]),
            isKeyframe: time == 0,
            frameCount: nil,
            isPreroll: preroll
        )
    }

    /// Run `order` the way the player's feed does: show what is ready, else read, else decode. The
    /// decoder makes each packet's time its picture, and nothing of those in `fails`.
    static func play(
        _ times: [Int64],
        order: inout DecodedPictureOrder<Int64>,
        preroll: Set<Int64> = [],
        fails: Set<Int64> = []
    ) -> [Int64] {
        var next = 0
        var shown: [Int64] = []
        while true {
            if let picture = order.nextToShow() {
                #expect(picture.time == picture.picture)
                shown.append(picture.time)
            } else if order.wantsPacket {
                if next < times.count {
                    order.add(packet(times[next], preroll: preroll.contains(times[next])))
                    next += 1
                } else {
                    order.endOfTrack()
                }
            } else if let (number, packet) = order.nextToDecode() {
                order.decoded(number, picture: fails.contains(packet.time) ? nil : packet.time)
            } else {
                return shown
            }
        }
    }

    @Test("pictures decoded fourteen places early come out in showing order, every one")
    func episodeOrder() {
        var order = DecodedPictureOrder<Int64>()
        let shown = Self.play(Self.episode, order: &order)
        #expect(shown == Self.episode.sorted())
        #expect(order.isFinished)
    }

    /// A picture shown at 200 read after three shown later than the one at 300: only a lookahead that
    /// reaches it holds 300 back.
    @Test("a lookahead reaching every picture shown earlier is what keeps the order", arguments: [
        (2, false), (4, true)
    ])
    func lookaheadMatters(lookahead: Int, sorted: Bool) {
        let times: [Int64] = [0, 300, 100, 400, 500, 600, 200]
        var order = DecodedPictureOrder<Int64>(lookahead: lookahead)
        let shown = Self.play(times, order: &order)
        #expect(shown.count == times.count)
        #expect((shown == times.sorted()) == sorted)
    }

    @Test("pictures already in order come out as they go in")
    func inOrder() {
        let times = (0..<40).map { Int64($0) * 40 }
        var order = DecodedPictureOrder<Int64>()
        #expect(Self.play(times, order: &order) == times)
    }

    @Test("a track shorter than the lookahead is all shown once it ends")
    func shortTrack() {
        var order = DecodedPictureOrder<Int64>()
        #expect(Self.play([0, 80, 40], order: &order) == [0, 40, 80])
        #expect(order.isFinished)
    }

    @Test("nothing is decoded until the lookahead is read past it, or the track ends")
    func readsAhead() {
        var order = DecodedPictureOrder<Int64>(lookahead: 3)
        order.add(Self.packet(0))
        order.add(Self.packet(40))
        #expect(order.wantsPacket)
        let early = order.nextToDecode()
        #expect(early == nil)
        order.add(Self.packet(80))
        #expect(!order.wantsPacket)
        let first = order.nextToDecode()
        #expect(first?.packet.time == 0)
        let second = order.nextToDecode()
        #expect(second == nil, "two read past it now")
        order.endOfTrack()
        let afterEnd = order.nextToDecode()
        #expect(afterEnd?.packet.time == 40)
        #expect(!order.wantsPacket, "nothing more to read once the track ends")
    }

    @Test("a picture waits while a packet that shows before it is still unanswered")
    func waitsForTheDecoder() throws {
        var order = DecodedPictureOrder<Int64>(lookahead: 1)
        order.add(Self.packet(80))
        order.add(Self.packet(40))
        order.endOfTrack()
        let sent = [order.nextToDecode(), order.nextToDecode()].compactMap(\.self)
        try #require(sent.count == 2)
        order.decoded(sent[0].number, picture: 80)
        let tooSoon = order.nextToShow()
        #expect(tooSoon == nil, "40 is with the decoder")
        order.decoded(sent[1].number, picture: 40)
        let shown = [order.nextToShow(), order.nextToShow()].compactMap { $0?.time }
        #expect(shown == [40, 80])
        #expect(order.isFinished)
    }

    @Test("pictures before a seek's target are decoded and never shown")
    func preroll() {
        var order = DecodedPictureOrder<Int64>()
        let shown = Self.play(Self.episode, order: &order, preroll: [0, 42, 83, 125, 167])
        #expect(shown == Self.episode.sorted().filter { $0 > 167 })
    }

    @Test("a packet the decoder makes nothing of holds nothing back")
    func failures() {
        var order = DecodedPictureOrder<Int64>()
        let shown = Self.play(Self.episode, order: &order, fails: [292, 918])
        #expect(shown == Self.episode.sorted().filter { $0 != 292 && $0 != 918 })
        #expect(order.isFinished)
    }

    @Test("a reset drops everything, and an answer from before it is ignored")
    func reset() throws {
        var order = DecodedPictureOrder<Int64>(lookahead: 1)
        order.add(Self.packet(0))
        order.add(Self.packet(40))
        let sent = order.nextToDecode()
        let stale = try #require(sent)
        order.reset()
        order.decoded(stale.number, picture: 0)
        let shown = order.nextToShow()
        #expect(shown == nil)
        #expect(order.wantsPacket)
        #expect(Self.play([1000, 1040], order: &order) == [1000, 1040])
    }
}
