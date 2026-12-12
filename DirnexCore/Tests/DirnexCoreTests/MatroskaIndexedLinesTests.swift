import Foundation
import Testing

@testable import DirnexCore

/// The subtitle lines on screen at a seek's target that began before the key picture reading starts
/// from, read from where the index says they are (PLAN.md §M45 ▸ Slice 5).
///
/// The built files put a key picture at the head of each cluster and index it, and index every
/// subtitle block with its place and its duration, as mkvmerge and FFmpeg do; each test then bends the
/// index the way a file on this Mac or a broken one does.
@Suite("Matroska lines on screen after a seek")
struct MatroskaIndexedLinesTests {
    private static let second: Int64 = 1_000_000_000
    private static let millisecond: Int64 = 1_000_000

    /// A block to put in a cluster: a key picture of track 1 of `size` bytes, or a subtitle line.
    private enum Item {
        case picture(at: UInt64, size: Int = 1)
        /// A line of `track` from `at` for `lasting` milliseconds, in a `BlockGroup` with its duration
        /// unless `simple`.
        case line(track: UInt64, at: UInt64, lasting: UInt64, text: String, simple: Bool = false)
    }

    /// What the index says of one block, before a test bends it.
    private struct Entry {
        let time: UInt64
        let track: UInt64
        var cluster: UInt64
        var relative: UInt64?
        var duration: UInt64?
    }

    /// A file of a picture track and subtitle tracks 2 to 5, in `clusters`, with its index after them;
    /// `bend` changes what the index says of each block. Track 5's blocks are stored with a `<` stripped
    /// from their heads.
    private func film(
        _ clusters: [(time: UInt64, items: [Item])],
        bend: (inout Entry) -> Void = { _ in }
    ) throws -> (file: MatroskaFile, source: CountingByteSource) {
        let tracks = MKV.tracks(
            [MKV.track(1, type: 1, codec: "V_MPEG4/ISO/AVC", [MKV.video(width: 64, height: 64)])]
                + (2...4).map { MKV.track($0, type: 17, codec: "S_TEXT/UTF8") }
                + [
                    MKV.track(
                        5,
                        type: 17,
                        codec: "S_TEXT/UTF8",
                        [MKV.compression(algorithm: 3, settings: [0x3C])]
                    )
                ]
        )
        var built: [[UInt8]] = []
        var entries: [Entry] = []
        var clusterAt = UInt64(
            MKV.positions([MKV.seekHead([(0x1C53BB6B, 0)]), MKV.info(), tracks]).last!
        )
            + UInt64(tracks.count)
        for (time, items) in clusters {
            let head = EBMLWriter.uint(0xE7, time)
            var relative = UInt64(head.count)
            var children: [[UInt8]] = []
            for item in items {
                let block: [UInt8]
                switch item {
                case let .picture(at, size):
                    let frame = [UInt8](repeating: 0xAA, count: size)
                    block = MKV.simpleBlock(track: 1, time: Int16(at - time), frames: [frame])
                    entries.append(Entry(time: at, track: 1, cluster: clusterAt, relative: relative))
                case let .line(track, at, lasting, text, simple):
                    let bytes = Array(text.utf8)
                    let start = Int16(at - time)
                    block = simple
                        ? MKV.simpleBlock(track: track, time: start, frames: [bytes])
                        : MKV.blockGroup(track: track, time: start, frame: bytes, duration: lasting)
                    entries.append(
                        Entry(
                            time: at,
                            track: track,
                            cluster: clusterAt,
                            relative: relative,
                            duration: lasting
                        )
                    )
                }
                children.append(block)
                relative += UInt64(block.count)
            }
            let cluster = MKV.cluster(time: time, children)
            built.append(cluster)
            clusterAt += UInt64(cluster.count)
        }
        let cues = EBMLWriter.parent(0x1C53BB6B, entries.sorted { $0.time < $1.time }.map { entry in
            var entry = entry
            bend(&entry)
            var position = [EBMLWriter.uint(0xF7, entry.track), EBMLWriter.uint(0xF1, entry.cluster)]
            if let relative = entry.relative { position.append(EBMLWriter.uint(0xF0, relative)) }
            if let duration = entry.duration { position.append(EBMLWriter.uint(0xB2, duration)) }
            return EBMLWriter.parent(
                0xBB,
                [EBMLWriter.uint(0xB3, entry.time), EBMLWriter.parent(0xB7, position)]
            )
        })
        let children = [MKV.seekHead([(0x1C53BB6B, clusterAt)]), MKV.info(), tracks] + built + [cues]
        let source = CountingByteSource(MKV.file(children))
        return (try MatroskaFile(source: source), source)
    }

    /// A demuxer of the picture and subtitle tracks 2 to 5 of `file`, sought to `milliseconds` with
    /// its cues read first, and how many reads the seek itself made.
    private func seek(
        _ file: MatroskaFile,
        _ source: CountingByteSource,
        to milliseconds: Int64,
        tracks: [UInt64] = [1, 2, 3, 4, 5]
    ) throws -> (demuxer: MatroskaDemuxer, reads: Int) {
        var demuxer = MatroskaDemuxer(file: file, tracks: tracks.compactMap(file.track(number:)))
        let cues = try file.cues()
        let before = source.reads.count
        try demuxer.seek(to: milliseconds * Self.millisecond, cues: cues, keyTrack: 1)
        return (demuxer, source.reads.count - before)
    }

    /// Every packet of `track` from here to the end, pulling the picture, by its time in milliseconds.
    private func rest(of track: UInt64, _ demuxer: inout MatroskaDemuxer) throws -> [Int64] {
        var times = demuxer.takeRead(track: track).map(\.time)
        while try demuxer.next(track: 1) != nil {
            times += demuxer.takeRead(track: track).map(\.time)
        }
        return times.map { $0 / Self.millisecond }
    }
}

extension MatroskaIndexedLinesTests {
    // MARK: - FFmpeg's file

    @Test("FFmpeg's file: a seek into a line that began a cluster earlier reads it, and once")
    func ffmpegFile() throws {
        let url = try #require(Bundle.module.url(
            forResource: "lavf-subtitles",
            withExtension: "mkv",
            subdirectory: "Fixtures/Matroska"
        ))
        let file = try MatroskaFile(source: FileByteSource(url: url))
        let cues = try file.cues()
        let english = cues.flatMap(\.positions).filter { $0.track == 2 }
        #expect(english.map(\.duration) == [2000, 2500, 1000, 1500], "FFmpeg writes CueDuration")

        // The 6 s picture starts the second cluster; the line from 4 s to 6.5 s lies in the first.
        var demuxer = MatroskaDemuxer(file: file, tracks: file.tracks)
        try demuxer.seek(to: 6_200 * Self.millisecond, keyTrack: 1)
        let waiting = demuxer.takeRead(track: 2)
        try #require(waiting.count == 1)
        #expect(
            waiting[0].time == 4 * Self.second && waiting[0].duration == 2_500 * Self.millisecond
        )
        #expect(String(data: waiting[0].data, encoding: .utf8)?.hasPrefix("<b>Bold</b>") == true)
        for track: UInt64 in [3, 4, 5] {
            #expect(
                demuxer.takeRead(track: track).isEmpty,
                "track \(track) shows nothing from before 6 s"
            )
        }
        #expect(try rest(of: 2, &demuxer) == [8000, 10000], "never read a second time")
    }

    // MARK: - Built files

    /// Two lines of track 2 still showing at 3.5 s and one that ended, and a line of each other track,
    /// all in the cluster at 1 s behind a picture larger than a read, and the next cluster's key
    /// picture at 3 s, where reading starts.
    private static let overlapping: [(time: UInt64, items: [Item])] = [
        (0, [.picture(at: 0)]),
        (1000, [
            .picture(at: 1000, size: 6000),
            .line(track: 2, at: 1000, lasting: 4000, text: "long"),
            .line(track: 3, at: 1000, lasting: 4000, text: "three"),
            .line(track: 5, at: 1500, lasting: 3000, text: "five"),
            .line(track: 2, at: 2000, lasting: 1000, text: "ended"),
            .line(track: 2, at: 2500, lasting: 2000, text: "over it"),
            .line(track: 4, at: 2600, lasting: 3000, text: "four")
        ]),
        (3000, [.picture(at: 3000), .line(track: 2, at: 3200, lasting: 1000, text: "next")])
    ]

    @Test(
        "two lines of a track showing at once both come, earliest first, and five lines cost two reads"
    )
    func overlappingLines() throws {
        let (file, source) = try film(Self.overlapping)
        var (demuxer, reads) = try seek(file, source, to: 3500)
        #expect(reads == 2, "the cluster's head, then one window of its lines")
        let waiting = demuxer.takeRead(track: 2)
        #expect(waiting.map(\.time) == [1 * Self.second, 2_500 * Self.millisecond])
        #expect(waiting.map { String(data: $0.data, encoding: .utf8) } == ["long", "over it"])
        let others = [UInt64(3), 4, 5].map { demuxer.takeRead(track: $0).map(\.time) }
        #expect(
            others == [[1 * Self.second], [2_600 * Self.millisecond], [1_500 * Self.millisecond]]
        )
        #expect(try rest(of: 2, &demuxer) == [3200], "the next cluster's line, as before")
    }

    @Test("a seek reads nothing for lines when none shows, or no subtitle track is played")
    func readsNothing() throws {
        let (file, source) = try film(Self.overlapping)
        var (demuxer, reads) = try seek(file, source, to: 5600)
        #expect(reads == 0, "every line before 3 s ended by 5 s, which the index says")
        #expect(demuxer.takeRead(track: 2).isEmpty)
        (demuxer, reads) = try seek(file, source, to: 3500, tracks: [1])
        #expect(reads == 0)
        #expect(demuxer.takeRead(track: 2).isEmpty)
        (demuxer, reads) = try seek(file, source, to: 2600)
        #expect(reads == 0, "the 1 s cluster is where reading starts, which meets every line")
        #expect(try rest(of: 2, &demuxer) == [1000, 2000, 2500, 3200])
    }

    @Test(
        "a position at the group, at the Block inside it as libmatroska 1.4.0 wrote, or at a simple block"
    )
    func whereThePositionPoints() throws {
        let (file, source) = try film([
            (0, [
                .picture(at: 0),
                .line(track: 2, at: 1000, lasting: 4000, text: "group"),
                .line(track: 3, at: 1000, lasting: 4000, text: "block"),
                .line(track: 4, at: 1000, lasting: 4000, text: "simple", simple: true),
                .line(track: 5, at: 1000, lasting: 4000, text: "i>stripped</i>")
            ]),
            (3000, [.picture(at: 3000)])
        ]) { entry in
            guard entry.track != 1 else { return }
            // The index says 4.4 s, so the duration shows which of the two was read.
            entry.duration = 4400
            // The group's own header is two bytes: its ID and a one-byte size.
            if entry.track == 3 { entry.relative! += 2 }
        }
        var (demuxer, _) = try seek(file, source, to: 3500)
        let durations = [UInt64(2), 3, 4].map { demuxer.takeRead(track: $0).map(\.duration) }
        #expect(
            durations == [[4 * Self.second], [4_400 * Self.millisecond], [4_400 * Self.millisecond]]
        )
        let stripped = demuxer.takeRead(track: 5).map { String(data: $0.data, encoding: .utf8) }
        #expect(stripped == ["<i>stripped</i>"], "the stripped head put back")
    }

    @Test("an index with no durations: the last line is read and judged by its block, and no other")
    func noDurations() throws {
        let (file, source) = try film([
            (0, [
                .picture(at: 0),
                .line(track: 2, at: 1000, lasting: 4000, text: "showing"),
                .line(track: 3, at: 1000, lasting: 4000, text: "missed"),
                .line(track: 3, at: 2500, lasting: 700, text: "ended")
            ]),
            (3000, [.picture(at: 3000)])
        ]) { entry in entry.duration = nil }
        var (demuxer, reads) = try seek(file, source, to: 3500)
        #expect(reads <= 4)
        #expect(demuxer.takeRead(track: 2).map(\.time) == [1 * Self.second])
        #expect(demuxer.takeRead(track: 3).isEmpty, "the line before the last is not looked for")
    }

    @Test("an index that names no block of the track there reads nothing, and the seek goes on")
    func staleIndex() throws {
        let (file, source) = try film([
            (0, [
                .picture(at: 0),
                .line(track: 2, at: 1000, lasting: 4000, text: "a"),
                .line(track: 3, at: 1000, lasting: 4000, text: "b"),
                .line(track: 4, at: 1000, lasting: 4000, text: "c"),
                .line(track: 5, at: 1000, lasting: 4000, text: "d")
            ]),
            (3000, [.picture(at: 3000)])
        ]) { entry in
            switch entry.track {
            case 2: entry.relative = 3 // the picture's block
            case 3: entry.relative! += 10000 // past the cluster
            case 4: entry.relative = nil // no place, as the 2010 file has none
            case 5: entry.cluster += 2 // not a cluster's head
            default: break
            }
        }
        var (demuxer, _) = try seek(file, source, to: 3500)
        for track: UInt64 in 2...5 {
            #expect(demuxer.takeRead(track: track).isEmpty, "track \(track)")
        }
        let picture = try #require(try demuxer.next(track: 1))
        #expect(picture.time == 3 * Self.second)
    }

    // MARK: - The index alone

    @Test("the positions showing: the last few at or before the target, and those that last past it")
    func positionsShowing() {
        let point = { (time: UInt64, duration: UInt64?) in
            MatroskaCuePoint(time: time, positions: [MatroskaCuePoint.Position(
                track: 2,
                clusterOffset: 0,
                relativePosition: 0,
                blockNumber: nil,
                duration: duration
            )])
        }
        // Ten lines that all last past 100, of which only the last eight are looked at.
        let long = (0..<10).map { point(UInt64($0), 1000) }
        #expect(
            MatroskaFile.positions(showingAt: 100, track: 2, in: long).map(\.time) == Array(2...9)
        )
        #expect(MatroskaFile.positions(showingAt: 100, track: 3, in: long).isEmpty)
        #expect(MatroskaFile.positions(showingAt: -1, track: 2, in: long).isEmpty)
        let mixed = [point(10, nil), point(20, 5), point(30, .max), point(200, 10)]
        #expect(
            MatroskaFile.positions(showingAt: 100, track: 2, in: mixed).map(\.time) == [30],
            "one ended, one with no duration before the last, and one after the target"
        )
        #expect(MatroskaFile.positions(showingAt: 24, track: 2, in: mixed).map(\.time) == [20])
        #expect(MatroskaFile.positions(showingAt: 25, track: 2, in: mixed).isEmpty, "ended at 25")
        #expect(MatroskaFile.positions(showingAt: 15, track: 2, in: mixed).map(\.time) == [10])
    }
}
