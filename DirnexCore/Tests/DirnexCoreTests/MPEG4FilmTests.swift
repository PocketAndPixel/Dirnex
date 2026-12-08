import Foundation
import Testing

@testable import DirnexCore
@testable import MPEG4Video

/// Where the film and FFmpeg are, apart from the suite, whose trait cannot name the suite itself. The
/// film's path comes from `DIRNEX_MPEG4_FILM`, so nothing of it is in the repository.
enum MPEG4Film {
    static let path = ProcessInfo.processInfo.environment["DIRNEX_MPEG4_FILM"] ?? ""
    static let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    }

    static var isHere: Bool {
        !path.isEmpty && FileManager.default.fileExists(atPath: path) && ffmpeg != nil
    }
}

/// The decoder against FFmpeg on a minute of a film (PLAN.md §M43 ▸ Slice 3): an AVI of Xvid's
/// advanced simple profile, with B-pictures and matrices of its own, as the share's films are. It
/// runs only with `DIRNEX_MPEG4_FILM` naming such a file and FFmpeg installed, and nothing of the film
/// is in the repository.
///
/// The packets come through the core's AVI reader, as the player takes them: from the key picture
/// before 10:00, with DivX's packed B-pictures unpacked, and each timed as it is shown. The same
/// packets, behind the file's configuration, go to FFmpeg as a raw stream, which it decodes twice:
/// with Xvid's IDCT, which it picks for Xvid's stream, and with its own default one. All three are
/// compared in showing order, a picture at a time, so no minute is ever held whole.
///
/// The bar is not §M43's first one, every picture at 55 dB. A predicted picture repeats the IDCT's
/// rounding through every picture after the key one, and this footage's flat areas leave many blocks
/// where IDCTs round apart. Over a minute from 10:00 of each of the share's eight films (2026-12-08),
/// FFmpeg's own `simple` IDCT scored 45.1 to 53.9 dB at worst against its `xvid` one, and this decoder
/// 45.2 to 53.3. So the bar is four relations, which hold whatever the IDCT:
/// - a key picture, which no rounding before it reaches, at 55 dB or better (58.5 at worst);
/// - each B-picture no further from FFmpeg's than the worse of the two anchors it is made from, less
///   1 dB (0.16 dB at most);
/// - the worst predicted picture within 1 dB of FFmpeg's `simple` IDCT's worst (0.6 dB at most);
/// - no sample further from FFmpeg's than its `simple` IDCT's furthest, plus 1 (8 against 7 once).
///
/// A median is no relation. On a key picture this decoder's IDCT sits further from Xvid's than
/// FFmpeg's own do, 58.5 to 60.1 dB against 58.6 to 66.4, and on a film whose predicted pictures drift
/// little that carries into their median, 1.5 dB under the `simple` IDCT's on one film.
@Suite(
    "MPEG-4 decoder, a film",
    .enabled(if: MPEG4Film.isHere, "needs DIRNEX_MPEG4_FILM and FFmpeg")
)
struct MPEG4FilmTests {
    /// 10:00, in nanoseconds.
    static let start: Int64 = 600 * 1_000_000_000

    /// A minute at the share's 25 pictures a second.
    static let count = 1500

    /// `count` packets of the film's picture stream from the key picture before `start`, and the
    /// headers the decoder is configured by.
    static func packets() throws -> (configuration: [UInt8], packets: [MediaPacket]) {
        let file = try AVIFile(source: FileByteSource(url: URL(fileURLWithPath: MPEG4Film.path)))
        let index = try file.index()
        let stream = try #require(file.streams.first { $0.kind == .video })
        let first = try index.entries(stream.number).first { $0.size > 0 }.map(file.read)
        let configuration = try #require(
            MPEG4Visual.configuration(stream.extraData) ?? first.flatMap(MPEG4Visual.configuration)
        )
        var demuxer = try AVIDemuxer(file: file, index: index, streams: [stream])
        demuxer.seek(to: start)
        var packets: [MediaPacket] = []
        while packets.count < count, let packet = try demuxer.next(track: UInt64(stream.number)) {
            packets.append(packet)
        }
        return ([UInt8](configuration), packets)
    }

    /// FFmpeg decoding a raw stream to 4:2:0 with `idct`, read a picture at a time from its output.
    final class FFmpegPictures {
        let process = Process()
        let output: FileHandle
        let width: Int
        let height: Int

        init(_ url: URL, idct: String, width: Int, height: Int) throws {
            self.width = width
            self.height = height
            process.executableURL = URL(fileURLWithPath: try #require(MPEG4Film.ffmpeg))
            process.arguments = [
                "-nostdin", "-loglevel", "error", "-idct", idct, "-f", "m4v", "-i", url.path,
                "-fps_mode", "passthrough", "-f", "rawvideo", "-pix_fmt", "yuv420p", "-"
            ]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            output = pipe.fileHandleForReading
            try process.run()
        }

        /// The next picture, or `nil` once FFmpeg has written its last.
        func next() throws -> MPEG4Picture? {
            let lumaSize = width * height, chromaSize = lumaSize / 4
            var bytes = Data()
            while bytes.count < lumaSize + 2 * chromaSize {
                guard let more = try output.read(upToCount: lumaSize + 2 * chromaSize - bytes.count),
                      !more.isEmpty else { break }
                bytes += more
            }
            if bytes.isEmpty { return nil }
            try #require(bytes.count == lumaSize + 2 * chromaSize, "a picture cut short")
            let all = [UInt8](bytes)
            return MPEG4Picture(
                width: width,
                height: height,
                luma: Array(all[..<lumaSize]),
                cb: Array(all[lumaSize..<lumaSize + chromaSize]),
                cr: Array(all[(lumaSize + chromaSize)...])
            )
        }

        deinit {
            if process.isRunning { process.terminate() }
        }
    }

    /// One picture shown: when the AVI reader times it, its coding type, how far it is from FFmpeg's
    /// with Xvid's IDCT, and how far FFmpeg's with its default IDCT is from that.
    struct Shown {
        let time: Int64
        let type: Int
        let ours: MPEG4DecoderTests.Distance
        let ffmpeg: MPEG4DecoderTests.Distance
    }

    /// The film's pictures, decoded here and twice by FFmpeg, in showing order; how many packets gave
    /// no picture; and how many macroblocks were concealed.
    struct Decoded {
        var shown: [Shown] = []
        var undecoded = 0
        var concealed = 0
    }

    /// A picture decoded, and when and as what the AVI reader says it is shown.
    struct Picture {
        let time: Int64
        let type: Int
        let picture: MPEG4Picture
    }

    static func decoded() throws -> Decoded {
        let (configuration, packets) = try packets()
        try #require(packets.count == count)
        let decoder = try #require(MPEG4Decoder(configuration: configuration))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("dirnex-mpeg4-film-\(UUID().uuidString).m4v")
        try Data(configuration + packets.flatMap { [UInt8]($0.data) }).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let (width, height) = (decoder.layer.width, decoder.layer.height)
        let xvid = try FFmpegPictures(url, idct: "xvid", width: width, height: height)
        let simple = try FFmpegPictures(url, idct: "simple", width: width, height: height)

        var decoded = Decoded()
        var held: Picture?
        func show(_ shown: Picture) throws {
            let reference = try #require(try xvid.next(), "FFmpeg gave fewer pictures")
            let other = try #require(try simple.next(), "FFmpeg gave fewer pictures")
            decoded.shown.append(Shown(
                time: shown.time,
                type: shown.type,
                ours: .init(shown.picture, reference),
                ffmpeg: .init(other, reference)
            ))
        }
        for packet in packets {
            let bytes = [UInt8](packet.data)
            let type = try #require(MPEG4DecoderTests.codingType(bytes))
            guard let picture = decoder.decode(bytes) else {
                decoded.undecoded += 1
                continue
            }
            let decodedPicture = Picture(time: packet.time, type: type, picture: picture)
            if type == 2 {
                try show(decodedPicture)
            } else {
                if let held { try show(held) }
                held = decodedPicture
            }
        }
        if let held { try show(held) }
        #expect(try xvid.next() == nil && simple.next() == nil, "FFmpeg gave more pictures")
        decoded.concealed = decoder.concealedMacroblocks
        return decoded
    }

    @Test("A minute of the film decodes as FFmpeg's does, B-pictures and key pictures included")
    func againstFFmpeg() throws {
        let decoded = try Self.decoded()
        let shown = decoded.shown
        #expect(decoded.undecoded == 0 && decoded.concealed == 0)
        let times = shown.map(\.time)
        #expect(zip(times, times.dropFirst()).allSatisfy { $0 < $1 }, "shown out of the AVI's order")
        let counts = (0...2).map { type in shown.filter { $0.type == type }.count }
        #expect(counts[0] >= 5 && counts[2] >= Self.count / 3, "I, P and B: \(counts)")

        let keys = shown.filter { $0.type == 0 }.map(\.ours.decibels)
        #expect(keys.allSatisfy { $0 >= 55 }, "key pictures: \(keys)")

        let anchors = shown.indices.filter { shown[$0].type != 2 }
        for index in shown.indices where shown[index].type == 2 {
            guard let before = anchors.last(where: { $0 < index }),
                  let after = anchors.first(where: { $0 > index }) else { continue }
            let floor = min(shown[before].ours.decibels, shown[after].ours.decibels) - 1
            #expect(shown[index].ours.decibels >= floor, "B-picture \(index)")
        }

        let predicted = shown.filter { $0.type == 1 }
        let ours = try #require(predicted.map(\.ours.decibels).min())
        let theirs = try #require(predicted.map(\.ffmpeg.decibels).min())
        #expect(ours >= theirs - 1, "worst predicted picture: \(ours) dB against FFmpeg's \(theirs)")
        let largest = shown.map(\.ours.largest).max() ?? 0
        let theirLargest = shown.map(\.ffmpeg.largest).max() ?? 0
        #expect(largest <= theirLargest + 1, "largest: \(largest) against FFmpeg's \(theirLargest)")
    }
}
