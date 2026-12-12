import Foundation
import Testing

@testable import DirnexCore

/// PGS as the demuxer reads it (PLAN.md §M45 ▸ Slice 8): its blocks carry no length, so none is dropped as
/// over before a seek's target, and the line on screen there is looked for in the clusters before.
@Suite("Matroska picture subtitles")
struct MatroskaPictureSubtitleTests {
    private static let second: Int64 = 1_000_000_000

    private static let tracks = MKV.tracks([
        MKV.track(1, type: 1, codec: "V_MPEG4/ISO/AVC", [MKV.video(width: 640, height: 360)]),
        MKV.track(2, type: 17, codec: "S_HDMV/PGS", [MKV.compression(algorithm: nil)]),
        MKV.track(3, type: 17, codec: "S_TEXT/UTF8")
    ])

    /// Five clusters a second apart, a key frame at the start of each. Track 2 has a line from 0.5 s, one
    /// from 1.5 s with a block to each segment whose end falls in the next cluster, and a clear at 4.2 s;
    /// a line of text runs from 0.5 s to 1 s. The index names each block's cluster as mkvmerge's does,
    /// with `pgs` deciding whether track 2 is in it.
    private func file(indexing pgs: Bool = true) throws -> (
        file: MatroskaFile,
        source: CountingByteSource
    ) {
        func line(_ segments: [[UInt8]]) -> [UInt8] { MKV.zlib(segments.flatMap(\.self)) }
        func block(_ time: Int16, _ segments: [[UInt8]]) -> [UInt8] {
            MKV.blockGroup(track: 2, time: time, frame: line(segments), duration: 0)
        }
        let first = PGS.line(at: 1)
        let second = PGS.line(1, at: 2)
        var contents = [[[UInt8]]](repeating: [], count: 5)
        contents[0] = [
            block(500, first),
            MKV.blockGroup(track: 3, time: 500, frame: Array("a".utf8), duration: 500)
        ]
        contents[1] = second[..<4].map { block($0 == second[0] ? 500 : 450, [$0]) }
        contents[2] = [block(-550, [second[4]])]
        contents[4] = [block(200, PGS.clear(2))]
        let clusters = contents.enumerated().map { index, blocks in
            MKV.cluster(
                time: UInt64(index * 1000),
                [MKV.simpleBlock(track: 1, time: 0, frames: [[UInt8(index)]])] + blocks
            )
        }
        func children(_ positions: [UInt64]) -> [[UInt8]] {
            let points = (0..<5).map { index -> (UInt64, [(UInt64, UInt64)]) in
                let named = [(UInt64(1), positions[index])]
                    + (pgs && !contents[index].isEmpty ? [(UInt64(2), positions[index])] : [])
                return (UInt64(index * 1000), named)
            }
            return [MKV.info(), Self.tracks, MKV.cues(points)] + clusters
        }
        let drafted = children(Array(repeating: 0, count: 5))
        let positions = Array(MKV.positions(drafted)[3...])
        let source = CountingByteSource(MKV.file(children(positions)))
        return try (MatroskaFile(source: source), source)
    }

    private func demuxer(_ file: MatroskaFile) -> MatroskaDemuxer {
        MatroskaDemuxer(file: file, tracks: file.tracks)
    }

    /// Track 2's blocks read up to the picture at `seconds`, after a seek there.
    private func read(_ demuxer: inout MatroskaDemuxer, to seconds: Int64) throws -> PGSSubtitles {
        while let packet = try demuxer.next(track: 1), packet.time < seconds * Self.second {}
        var subtitles = PGSSubtitles()
        for packet in demuxer.takeRead(track: 2) { subtitles.append(packet) }
        return subtitles
    }

    /// Put the next earlier cluster's blocks of track 2 before `subtitles`.
    private func lookBack(_ demuxer: inout MatroskaDemuxer, _ subtitles: inout PGSSubtitles) throws {
        let earlier = demuxer.readEarlier(track: 2)
        subtitles.prepend(try #require(earlier))
    }

    private func line(_ subtitles: PGSSubtitles, _ seconds: Double) -> Int? {
        subtitles.cue(at: Int64(seconds * Double(Self.second)))?.picture?.parts.first?.x
    }

    @Test("read from the start, each line shows until the next, whatever length its block states")
    func fromStart() throws {
        var demuxer = try demuxer(file().file)
        var packets: [MediaPacket] = []
        while try demuxer.next(track: 1) != nil { packets += demuxer.takeRead(track: 2) }
        #expect(packets.count == 7)
        #expect(packets.allSatisfy { $0.duration == nil }, "the 0 the muxer wrote is no length")
        var subtitles = PGSSubtitles()
        for packet in packets { subtitles.append(packet) }
        #expect([0.4, 0.5, 1.4, 1.5, 4.1, 4.2].map { line(subtitles, $0) } == [nil, 1, 1, 2, 2, nil])
        #expect(demuxer.readEarlier(track: 2) == nil, "nothing lies before the start")
    }

    @Test(
        "a line that began before the target in the same cluster is handed over, and text over by then is not"
    )
    func sameCluster() throws {
        var demuxer = try demuxer(file().file)
        try demuxer.seek(to: 1_000_000_000 - 1, keyTrack: 1)
        #expect(try demuxer.next(track: 1)?.time == 0)
        #expect(demuxer.takeRead(track: 2).map(\.time) == [500_000_000])
        #expect(demuxer.takeRead(track: 3).count == 1, "a nanosecond left")
        try demuxer.seek(to: 1_000_000_000, keyTrack: 1)
        _ = try demuxer.next(track: 1)
        #expect(demuxer.takeRead(track: 3).isEmpty)
    }

    @Test(
        "a seek reads nothing for the line on screen until asked, then the nearest cluster with the track"
    )
    func lookBack() throws {
        let (file, source) = try file()
        var demuxer = demuxer(file)
        try demuxer.seek(to: 3 * Self.second, keyTrack: 1)
        var subtitles = try read(&demuxer, to: 3)
        #expect(!subtitles.isKnown(at: 3 * Self.second))
        // Cluster 2 holds the line's end alone, and cluster 1 the rest of it.
        try lookBack(&demuxer, &subtitles)
        #expect(!subtitles.isKnown(at: 3 * Self.second))
        let reads = source.reads.count
        try lookBack(&demuxer, &subtitles)
        #expect(source.reads.count > reads)
        #expect(line(subtitles, 3) == 2)
        try lookBack(&demuxer, &subtitles)
        #expect(line(subtitles, 1) == 1)
        #expect(demuxer.readEarlier(track: 2) == nil, "the first cluster was the last")
        #expect(
            try demuxer.next(track: 1)?.time == 4 * Self.second,
            "the reading went on where it was"
        )
        #expect(demuxer.takeRead(track: 2).count == 1)
        try demuxer.seek(to: 3 * Self.second, keyTrack: 1)
        #expect(demuxer.readEarlier(track: 2)?.count == 1, "a seek starts over from where it reads")
    }

    @Test("nothing comes for a track the index leaves out, one not played, or a file with no index")
    func noLookBack() throws {
        var demuxer = try demuxer(file(indexing: false).file)
        try demuxer.seek(to: 3 * Self.second, keyTrack: 1)
        #expect(demuxer.readEarlier(track: 2) == nil)
        #expect(demuxer.readEarlier(track: 9) == nil)
        let bare = MKV.file([MKV.info(), Self.tracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 1, time: 0, frames: [[1]])
        ])])
        var walked = try MatroskaDemuxer(file: MatroskaFile(source: bare), tracks: [])
        try walked.seek(to: Self.second, keyTrack: nil)
        #expect(walked.readEarlier(track: 2) == nil)
    }

    @Test("a damaged frame is passed over, and the film goes on")
    func damaged() throws {
        let whole = MKV.zlib(PGS.line(at: 1).flatMap(\.self))
        let file = try MatroskaFile(source: MKV.file([MKV.info(), Self.tracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 1, time: 0, frames: [[1]]),
            MKV.simpleBlock(track: 2, time: 10, frames: [whole.dropLast(3)]),
            MKV.simpleBlock(track: 2, time: 20, frames: [whole]),
            MKV.simpleBlock(track: 1, time: 40, frames: [[2]])
        ])]))
        var demuxer = demuxer(file)
        #expect(try demuxer.next(track: 1)?.data == Data([1]))
        #expect(demuxer.takeRead(track: 2).map(\.time) == [20_000_000])
        #expect(try demuxer.next(track: 1)?.data == Data([2]))
    }
}
