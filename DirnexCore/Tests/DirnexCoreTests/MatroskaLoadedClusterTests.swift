import Foundation
import Testing

@testable import DirnexCore

/// Clusters read in one go, their frames taken from memory, and read one ahead of the player (PLAN.md
/// §M42 ▸ Playback over a share).
///
/// Every frame is checked against the bytes it was written with, or against `frame(_:of:)`, which reads
/// it from the file: an offset into the held bytes that is off by one reads a neighbour's bytes.
@Suite("Matroska clusters read whole")
struct MatroskaLoadedClusterTests {
    /// Twenty pictures of 8 KiB and a laced sound block between each two, so the cluster is well past
    /// the 64 KiB a header's window reads.
    static func largeCluster() -> [UInt8] {
        var blocks: [[UInt8]] = []
        for index in 0..<20 {
            blocks.append(MKV.simpleBlock(
                track: 1,
                time: Int16(index * 40),
                frames: MatroskaClusterTests.frames([8 * 1024], seed: UInt8(index))
            ))
            blocks.append(MKV.simpleBlock(
                track: 2,
                time: Int16(index * 40),
                lacing: .ebml,
                frames: MatroskaClusterTests.frames(
                    MatroskaClusterTests.frameSizes,
                    seed: UInt8(index)
                )
            ))
        }
        return MKV.cluster(time: 0, blocks)
    }

    private func firstOffset(_ file: MatroskaFile) throws -> UInt64 {
        try #require(file.firstClusterOffset)
    }

    @Test("a cluster read whole costs its header's window and one read more, and its frames none")
    func oneRead() throws {
        let cluster = Self.largeCluster()
        // A Void after it, so the 16 bytes read past its end are there to be read.
        let source = CountingByteSource(
            MKV.file([MKV.info(), MKV.plainTracks, cluster, MKV.void(100)])
        )
        let file = try MatroskaFile(source: source)
        let start = try firstOffset(file)
        let before = source.reads.count
        let loaded = try #require(try file.loadCluster(from: start))
        let reads = source.reads.dropFirst(before)
        #expect(loaded.isHeld)
        #expect(reads.count == 2)
        let end = start + UInt64(cluster.count)
        #expect(reads.allSatisfy { $0.lowerBound >= start && $0.upperBound <= end + 16 })
        #expect(
            reads.map(\.count).reduce(0, +) == cluster.count + 16,
            "each byte once, and 16 past it"
        )
        let blocks = loaded.cluster.blocks
        #expect(blocks.count == 40)
        let held = try blocks.map { block in try block.frames.indices.map {
            try file.frame($0, of: block, in: loaded)
        } }
        #expect(source.reads.count == before + 2, "no frame read from the file")
        let fromFile = try blocks.map { block in try block.frames.indices.map { try file.frame(
            $0,
            of: block
        ) } }
        #expect(held == fromFile)
        #expect(held.allSatisfy { $0.allSatisfy { $0.startIndex == 0 } }, "each frame its own bytes")
    }

    @Test("every lacing comes out of memory as it was written", arguments: MKV.Lacing.allCases)
    func lacing(_ lacing: MKV.Lacing) throws {
        let written = lacing == .fixed ? MatroskaClusterTests.frames(Array(repeating: 300, count: 6))
            : lacing == .none ? MatroskaClusterTests.frames([777])
            : MatroskaClusterTests.frames(MatroskaClusterTests.frameSizes)
        let file = try MatroskaFile(source: MKV.file([MKV.info(), MKV.plainTracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 2, time: 0, lacing: lacing, frames: written)
        ])]))
        let loaded = try #require(try file.loadCluster(from: firstOffset(file)))
        #expect(loaded.isHeld)
        let block = try #require(loaded.cluster.blocks.first)
        let read = try block.frames.indices.map { try [UInt8](file.frame($0, of: block, in: loaded)) }
        #expect(read == written)
    }

    @Test("a header-stripped track's bytes are put back in front of each frame from memory")
    func headerStripping() throws {
        let tracks = MKV.tracks([MKV.track(1, type: 2, codec: "A_AC3", [
            MKV.compression(algorithm: 3, settings: [0x0B, 0x77])
        ])])
        let file = try MatroskaFile(source: MKV.file([MKV.info(), tracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 1, time: 0, lacing: .fixed, frames: [[1, 2], [3, 4]])
        ])]))
        let loaded = try #require(try file.loadCluster(from: firstOffset(file)))
        let block = try #require(loaded.cluster.blocks.first)
        #expect(try block.frames.indices.map { try [UInt8](file.frame($0, of: block, in: loaded)) } == [
            [0x0B, 0x77, 1, 2], [0x0B, 0x77, 3, 4]
        ])
    }

    @Test("a cluster of unknown size, or one past the limit, has its frames read from the file")
    func notHeld() throws {
        let unknown = try MatroskaFile(source: MKV.file([MKV.info(), MKV.plainTracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 1, time: 0, frames: [[1, 2, 3]]),
            MKV.simpleBlock(track: 2, time: 0, lacing: .xiph, frames: [[4], [5, 6]])
        ], size: .unknown)]))
        let source = CountingByteSource(MKV.file([MKV.info(), MKV.plainTracks, Self.largeCluster()]))
        let large = try MatroskaFile(source: source)
        let cases = try [
            (unknown, #require(try unknown.loadCluster(from: firstOffset(unknown)))),
            (large, #require(try large.loadCluster(from: firstOffset(large), limit: 100 * 1024)))
        ]
        for (file, loaded) in cases {
            #expect(!loaded.isHeld)
            #expect(try loaded.cluster == file.cluster(from: firstOffset(file)))
            for block in loaded.cluster.blocks {
                for index in block.frames.indices {
                    #expect(
                        try file.frame(index, of: block, in: loaded) == file.frame(index, of: block)
                    )
                }
            }
        }
        #expect(try unknown.loadCluster(from: firstOffset(unknown)).map { block in
            try block.cluster.blocks.flatMap { one in
                try one.frames.indices.map { try [UInt8](unknown.frame($0, of: one, in: block)) }
            }
        } == [[1, 2, 3], [4], [5, 6]])
        #expect(
            !source.reads.contains { $0.count > 64 * 1024 },
            "nothing past the limit read in one go"
        )
    }

    @Test("a small cluster the header's window already holds is kept, whatever the limit")
    func smallHeld() throws {
        let source = CountingByteSource(MKV.file([MKV.info(), MKV.plainTracks, MKV.cluster(time: 0, [
            MKV.simpleBlock(track: 1, time: 0, frames: [[1, 2, 3]])
        ])]))
        let file = try MatroskaFile(source: source)
        let before = source.reads.count
        let loaded = try #require(try file.loadCluster(from: firstOffset(file), limit: 10))
        #expect(loaded.isHeld)
        let block = try #require(loaded.cluster.blocks.first)
        #expect(try [UInt8](file.frame(0, of: block, in: loaded)) == [1, 2, 3])
        #expect(source.reads.count == before + 1, "the header's window, and nothing more")
    }

    @Test("a file cut inside a cluster loads the blocks that are whole")
    func cut() throws {
        let cluster = Self.largeCluster()
        let whole = MKV.file([MKV.info(), MKV.plainTracks, cluster]).data
        let source = DataByteSource(whole.prefix(whole.count - cluster.count / 2))
        let file = try MatroskaFile(source: source)
        let indexed = try #require(try file.cluster(from: firstOffset(file)))
        let loaded = try #require(try file.loadCluster(from: firstOffset(file)))
        #expect(loaded.cluster == indexed)
        #expect(loaded.cluster.isTruncated)
        #expect(loaded.isHeld)
        let blocks = loaded.cluster.blocks
        #expect(!blocks.isEmpty && blocks.count < 40)
        for block in blocks {
            for index in block.frames.indices {
                #expect(try file.frame(index, of: block, in: loaded) == file.frame(index, of: block))
            }
        }
    }

    @Test(
        "clusters read whole are the clusters indexed piece by piece, elements between them stepped over"
    )
    func sameIndex() throws {
        let file = try MatroskaFile(source: MKV.file([
            MKV.info(), MKV.plainTracks,
            MatroskaDemuxerTests.cluster(at: 0), MKV.void(40), Self.largeCluster(),
            MKV.cues([(0, [(1, 0)])]), MatroskaDemuxerTests.cluster(at: 2)
        ]))
        var indexed: [MatroskaCluster] = []
        var offset = file.firstClusterOffset
        while let at = offset, let cluster = try file.cluster(from: at) {
            indexed.append(cluster)
            offset = cluster.nextOffset
        }
        var loaded: [MatroskaCluster] = []
        offset = file.firstClusterOffset
        while let at = offset, let cluster = try file.loadCluster(from: at) {
            #expect(cluster.isHeld)
            loaded.append(cluster.cluster)
            offset = cluster.cluster.nextOffset
        }
        #expect(indexed.count == 3)
        #expect(loaded == indexed)
    }
}

/// The next cluster read ahead of a player, on a queue of its own (PLAN.md §M42 ▸ Playback over a share).
@Suite("Matroska clusters read ahead")
struct MatroskaClusterReadAheadTests {
    /// Four one-second clusters with a cue each, as `MatroskaDemuxerTests` lays a file out.
    static func file(_ source: (DataByteSource) -> any RandomAccessByteSource) throws -> (
        file: MatroskaFile,
        clusters: [UInt64]
    ) {
        let clusters = (0..<4).map { MatroskaDemuxerTests.cluster(at: $0) }
        let head = [MKV.seekHead([(0x1C53BB6B, 0)]), MKV.info(), MatroskaDemuxerTests.tracks]
        let positions = MKV.positions(head + clusters)
        let points = clusters.indices.map { (
            UInt64($0 * 1000),
            [(UInt64(1), positions[head.count + $0])]
        ) }
        let cuesPosition = positions.last! + UInt64(clusters.last!.count)
        let children = [MKV.seekHead([(0x1C53BB6B, cuesPosition)])] + head.dropFirst() + clusters + [
            MKV.cues(points)
        ]
        let base = MKV.segmentDataOffset(children)
        let file = try MatroskaFile(source: source(MKV.file(children)))
        return (file, clusters.indices.map { base + positions[head.count + $0] })
    }

    /// Every packet of both tracks: reading a while, seeking forward, reading, seeking back and reading
    /// to the end.
    private func packets(readingAhead: Bool) throws -> [MediaPacket] {
        let file = try Self.file { $0 }.file
        var demuxer = MatroskaDemuxer(file: file, tracks: file.tracks, readingAhead: readingAhead)
        var packets: [MediaPacket] = []
        func take(_ count: Int) throws {
            for _ in 0..<count {
                for track: UInt64 in [1, 2] {
                    if let packet = try demuxer.next(track: track) { packets.append(packet) }
                }
            }
        }
        try take(30)
        try demuxer.seek(to: 2_500_000_000, keyTrack: 1)
        try take(10)
        try demuxer.seek(to: 600_000_000, keyTrack: 1)
        try take(200)
        return packets
    }

    @Test("the next cluster is read before it is asked for")
    func readsAhead() throws {
        let watched = try Self.file { WatchedByteSource($0) }
        let source = try #require(watched.file.source as? WatchedByteSource)
        let next = watched.clusters[1]
        var demuxer = MatroskaDemuxer(
            file: watched.file,
            tracks: watched.file.tracks,
            readingAhead: true
        )
        #expect(try demuxer.next(track: 1) != nil)
        #expect(
            source.waitForRead(startingAt: next, seconds: 10),
            "the second cluster, not yet asked for"
        )

        let plain = try Self.file { WatchedByteSource($0) }
        let plainSource = try #require(plain.file.source as? WatchedByteSource)
        var inTurn = MatroskaDemuxer(file: plain.file, tracks: plain.file.tracks)
        #expect(try inTurn.next(track: 1) != nil)
        #expect(
            !plainSource.waitForRead(startingAt: plain.clusters[1], seconds: 0.2),
            "read in turn"
        )
    }

    @Test("the packets read ahead are the packets read in turn, across seeks both ways")
    func samePackets() throws {
        let inTurn = try packets(readingAhead: false)
        let ahead = try packets(readingAhead: true)
        #expect(inTurn.count > 200)
        #expect(ahead == inTurn)
    }

    @Test("a seek lets the cluster read ahead go, and reads ahead from where it lands")
    func seekLetsGo() throws {
        let (file, clusters) = try Self.file { $0 }
        let readAhead = MatroskaClusterReadAhead(file: file)
        let first = try #require(try readAhead.cluster(from: clusters[0]))
        #expect(first.cluster.nextOffset == clusters[1])
        #expect(readAhead.isReadingAhead)
        let landed = try #require(try readAhead.cluster(from: clusters[3]))
        #expect(landed.cluster.offset == clusters[3])
        #expect(landed.cluster.timestamp == 3000)
        let cues = try #require(landed.cluster.nextOffset, "the cues follow the last cluster")
        #expect(try readAhead.cluster(from: cues) == nil, "and hold no cluster")
        let again = try #require(try readAhead.cluster(from: clusters[1]))
        #expect(again.cluster.timestamp == 1000)
        #expect(try readAhead.cluster(from: clusters[2])?.cluster.timestamp == 2000)
    }

    @Test("a cluster that cannot be read fails where it is asked for, read ahead or not")
    func failure() throws {
        for readingAhead in [false, true] {
            let (file, clusters) = try Self.file { WatchedByteSource($0) }
            let source = try #require(file.source as? WatchedByteSource)
            source.failing = clusters[2]
            var demuxer = MatroskaDemuxer(
                file: file,
                tracks: file.tracks,
                readingAhead: readingAhead
            )
            var pictures = 0
            #expect(throws: POSIXError.self) {
                while try demuxer.next(track: 1) != nil { pictures += 1 }
            }
            #expect(pictures == 50, "two clusters of 25, read ahead \(readingAhead)")
        }
    }
}

/// A source that notes where each read starts, so a test can wait for one, and fails every read from
/// `failing` on.
final class WatchedByteSource: RandomAccessByteSource, @unchecked Sendable {
    private let inner: any RandomAccessByteSource
    private let condition = NSCondition()
    private var starts: [UInt64] = []
    private var failingFrom: UInt64?

    init(_ inner: any RandomAccessByteSource) {
        self.inner = inner
    }

    var length: UInt64 { inner.length }

    var failing: UInt64? {
        get { condition.withLock { failingFrom } }
        set { condition.withLock { failingFrom = newValue } }
    }

    func read(at offset: UInt64, count: Int) throws -> Data {
        let fails = condition.withLock {
            starts.append(offset)
            condition.broadcast()
            return failingFrom.map { offset >= $0 } ?? false
        }
        if fails { throw POSIXError(.EIO) }
        return try inner.read(at: offset, count: count)
    }

    /// Whether a read starting at `offset` came, waiting up to `seconds` for it.
    func waitForRead(startingAt offset: UInt64, seconds: Double) -> Bool {
        let deadline = Date(timeIntervalSinceNow: seconds)
        condition.lock()
        defer { condition.unlock() }
        while !starts.contains(offset) {
            guard condition.wait(until: deadline) else { return starts.contains(offset) }
        }
        return true
    }
}
