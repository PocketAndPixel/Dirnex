import Foundation
import Testing

@testable import DirnexCore
@testable import VC1Video

/// The VC-1 decoder against FFmpeg on the WMV sample on this Mac (PLAN.md §M44 ▸ Slice 3): a WMV3
/// main-profile stream at 2560 × 1440 with the loop filter on, as Microsoft's encoder wrote it. It runs
/// only with `DIRNEX_ASF_SAMPLES` naming the samples' folder and FFmpeg installed, and nothing of the
/// sample is in the repository.
///
/// The packets come through the core's ASF reader, as the player takes them, and only the key
/// pictures are decoded, since this slice decodes no P-pictures. FFmpeg decodes the same file with
/// `-skip_frame nokey`, which gives the same pictures, and each has to match byte for byte: VC-1's
/// transform and filter are exact in integers.
@Suite(
    "VC-1 decoder, the WMV sample",
    .enabled(
        if: ASFSamples.folder != nil && MPEG4Film.ffmpeg != nil,
        "needs DIRNEX_ASF_SAMPLES and FFmpeg"
    )
)
struct VC1SampleTests {
    @Test("every key picture matches FFmpeg's, byte for byte")
    func keyPictures() throws {
        let url = try #require(ASFSamples.url("sample-1440p.wmv"))
        let file = try ASFFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.isPicture })
        let video = try #require(stream.video)
        let decoder = try #require(
            VC1Decoder(
                width: video.width,
                height: video.height,
                configuration: [UInt8](stream.extraData)
            )
        )
        let reference = try VC1Reference(url, width: video.width, height: video.height)
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var count = 0
        while let packet = try demuxer.next(track: UInt64(stream.number)) {
            guard packet.isKeyframe else { continue }
            let picture = try #require(
                decoder.decode([UInt8](packet.data)),
                "key picture \(count) decoded nothing"
            )
            let theirs = try #require(try reference.next(), "FFmpeg gave fewer key pictures")
            let report = VC1Difference(picture, theirs)
            #expect(report.isNone, "key picture \(count): \(report)")
            count += 1
        }
        #expect(count == 11)
        #expect(try reference.next() == nil, "FFmpeg gave more key pictures")
        #expect(decoder.damagedPictures == 0)
    }

    /// The negative control: FFmpeg's first key picture without its loop filter differs from ours, so
    /// the match above holds the filter, not only the blocks under it.
    @Test("FFmpeg's picture without its loop filter differs")
    func withoutFilter() throws {
        let url = try #require(ASFSamples.url("sample-1440p.wmv"))
        let file = try ASFFile(source: FileByteSource(url: url))
        let stream = try #require(file.streams.first { $0.isPicture })
        let video = try #require(stream.video)
        let decoder = try #require(
            VC1Decoder(
                width: video.width,
                height: video.height,
                configuration: [UInt8](stream.extraData)
            )
        )
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var packet = try #require(try demuxer.next(track: UInt64(stream.number)))
        while !packet.isKeyframe {
            packet = try #require(try demuxer.next(track: UInt64(stream.number)))
        }
        let picture = try #require(decoder.decode([UInt8](packet.data)))
        let unfiltered = try VC1Reference(
            url,
            width: video.width,
            height: video.height,
            filter: false
        )
        let theirs = try #require(try unfiltered.next())
        #expect(VC1Difference(picture, theirs).planes[0].differing > 100_000)
    }
}

/// FFmpeg's key pictures of a file, in 4:2:0, read a picture at a time from its output.
final class VC1Reference {
    private let process = Process()
    private let output: FileHandle
    private let width: Int
    private let height: Int

    /// `filter: false` turns FFmpeg's loop filter off, for a negative control.
    init(_ url: URL, width: Int, height: Int, filter: Bool = true) throws {
        self.width = width
        self.height = height
        process.executableURL = URL(fileURLWithPath: try #require(MPEG4Film.ffmpeg))
        process.arguments = [
            "-nostdin", "-loglevel", "error", "-threads", "1", "-skip_frame", "nokey",
            "-skip_loop_filter", filter ? "none" : "all", "-i", url.path,
            "-map", "0:v:0", "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p",
            "-"
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        output = pipe.fileHandleForReading
        try process.run()
    }

    deinit {
        process.terminate()
    }

    /// The next picture, or `nil` once FFmpeg has written its last.
    func next() throws -> VC1Picture? {
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        let lumaSize = width * height, chromaSize = chromaWidth * chromaHeight
        var bytes = Data()
        while bytes.count < lumaSize + 2 * chromaSize {
            guard let more = try output.read(upToCount: lumaSize + 2 * chromaSize - bytes.count),
                  !more.isEmpty else { break }
            bytes += more
        }
        if bytes.isEmpty { return nil }
        try #require(bytes.count == lumaSize + 2 * chromaSize, "a picture cut short")
        let all = [UInt8](bytes)
        return VC1Picture(
            width: width,
            height: height,
            luma: Array(all[0..<lumaSize]),
            cb: Array(all[lumaSize..<lumaSize + chromaSize]),
            cr: Array(all[(lumaSize + chromaSize)...])
        )
    }
}

/// Where two pictures differ: per plane, how many samples and the first one, as macroblock and place.
struct VC1Difference: CustomStringConvertible {
    struct Plane {
        let name: String
        let differing: Int
        let largest: Int
        let first: (x: Int, y: Int)?
    }

    let planes: [Plane]

    init(_ ours: VC1Picture, _ theirs: VC1Picture) {
        let chromaWidth = (ours.width + 1) / 2
        planes = [
            ("Y", ours.luma, theirs.luma, ours.width), ("Cb", ours.cb, theirs.cb, chromaWidth),
            ("Cr", ours.cr, theirs.cr, chromaWidth)
        ].map { name, mine, other, width in
            var count = 0, largest = 0
            var first: (x: Int, y: Int)?
            for index in mine.indices where mine[index] != other[index] {
                count += 1
                largest = max(largest, abs(Int(mine[index]) - Int(other[index])))
                if first == nil { first = (index % width, index / width) }
            }
            return Plane(name: name, differing: count, largest: largest, first: first)
        }
    }

    var isNone: Bool {
        planes.allSatisfy { $0.differing == 0 }
    }

    var description: String {
        planes.map { plane in
            guard let first = plane.first else { return "\(plane.name) same" }
            let place = "first at (\(first.x), \(first.y))"
            return "\(plane.name) \(plane.differing) differ, by up to \(plane.largest), \(place)"
        }.joined(separator: "; ")
    }
}
