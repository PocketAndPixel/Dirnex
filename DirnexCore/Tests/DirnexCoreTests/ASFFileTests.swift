import CryptoKit
import Foundation
import Testing

@testable import DirnexCore

/// The ASF fixtures (PLAN.md §M44 ▸ Slice 1), written by `scripts/generate_asf_fixtures.py`: three
/// from FFmpeg's muxer and one minted byte by byte, each with FFmpeg's reading of its objects beside it.
enum ASFFixtures {
    static func data(_ name: String) throws -> Data {
        let parts = name.split(separator: ".", maxSplits: 1)
        guard let url = Bundle.module.url(
            forResource: String(parts[0]),
            withExtension: String(parts[1]),
            subdirectory: "Fixtures/ASF"
        ) else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }

    static func open(_ name: String) throws -> ASFFile {
        try ASFFile(source: DataByteSource(data(name)))
    }

    /// One object as FFmpeg reads it, or as the demuxer gives it.
    struct Object: Equatable, CustomStringConvertible {
        let stream: Int
        let milliseconds: Int64
        let size: Int
        let isKeyframe: Bool
        let md5: String

        var description: String { "\(stream)@\(milliseconds) \(size)\(isKeyframe ? "K" : "") \(md5)" }

        init(stream: Int, milliseconds: Int64, size: Int, isKeyframe: Bool, md5: String) {
            self.stream = stream
            self.milliseconds = milliseconds
            self.size = size
            self.isKeyframe = isKeyframe
            self.md5 = md5
        }

        init(_ packet: MediaPacket) {
            self.init(
                stream: Int(packet.track),
                milliseconds: packet.time / 1_000_000,
                size: packet.data.count,
                isKeyframe: packet.isKeyframe,
                md5: Insecure.MD5.hash(data: packet.data).map { String(format: "%02x", $0) }.joined()
            )
        }
    }

    /// FFmpeg's objects of `name`, each stream's in its order, the streams by number; or, with `frames`,
    /// the frames its parser cuts them into.
    static func ffmpegObjects(_ name: String, frames: Bool = false) throws -> [Object] {
        let list = name + (frames ? ".frames.csv" : ".objects.csv")
        guard let text = try String(bytes: data(list), encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return text.split(separator: "\n").dropFirst().map { line in
            let fields = line.split(separator: ",").map(String.init)
            return Object(
                stream: Int(fields[0]) ?? -1,
                milliseconds: Int64(fields[1]) ?? -1,
                size: Int(fields[2]) ?? -1,
                isKeyframe: fields[3] == "1",
                md5: fields[4]
            )
        }
    }

    /// Every object of every stream of `file`, from `demuxer`, the streams by number.
    static func objects(_ file: ASFFile, _ demuxer: inout ASFDemuxer) throws -> [Object] {
        var objects: [Object] = []
        for stream in file.streams.sorted(by: { $0.number < $1.number }) {
            while let packet = try demuxer.next(track: UInt64(stream.number)) {
                objects.append(Object(packet))
            }
        }
        return objects
    }
}

@Suite("ASF file")
struct ASFFileTests {
    @Test("the minted file's header: four streams, one nested in its extended properties")
    func mintedHeader() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        #expect(file.streams.map(\.number) == [1, 2, 3, 4])
        #expect(file.streams.map(\.kind) == [.video, .audio, .audio, .audio])
        #expect(file.properties.preroll == 1000)
        #expect(file.packetSize == 120)
        #expect(file.properties.packetCount == 5)
        #expect(abs((file.durationSeconds ?? 0) - 0.1) < 1e-9, "1.1 s played less the 1 s preroll")
        #expect(MediaSummary(asf: file).facts == "64×48 · ZZZZ · PCM")
    }

    @Test("the extended stream properties: payload extensions, a frame time and a language")
    func extendedProperties() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        let picture = try #require(file.stream(number: 1))
        #expect(picture.payloadExtensions == [
            .init(id: .sampleDuration, size: 2),
            .init(id: ASFGUID("0D1D3B5A-6E7F-4C2B-9A11-5E2F00ABCDEF"), size: nil)
        ])
        #expect(picture.averageFrameDuration == 40_000_000)
        #expect(picture.language == "en-us")
        #expect(file.stream(number: 2)?.language == "ru-ru")
        #expect(file.stream(number: 4)?.language == nil, "no extended properties")
        let plan = ASFPlaybackPlan(tracks: file.streams, language: "ru") { $0.isSound }
        #expect(plan.audio?.number == 2, "the Russian sound for a Russian app")
    }

    @Test("the metadata gives the picture its pixel shape, which its format carries")
    func pixelShape() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        let picture = try #require(file.stream(number: 1))
        #expect(picture.pixelAspectRatio == .init(horizontal: 4, vertical: 3))
        #expect(picture.video?.compression == "ZZZZ")
        #expect(picture.sampleFormat(firstFrame: nil) == nil, "a code no decoder takes")
    }

    @Test("an audio spread with a span over 1 is kept, and one of 1 is not")
    func spread() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        #expect(file.stream(number: 3)?.spread == .init(span: 2, packetLength: 8, chunkLength: 4))
        #expect(file.stream(number: 2)?.spread == nil)
    }

    @Test("WMV2 and WMA v2 from FFmpeg: named on the card, and decoded by nothing here")
    func windowsMedia() throws {
        let file = try ASFFixtures.open("lavf-wmv2-wmav2.asf")
        #expect(MediaSummary(asf: file).facts == "64×48 · Windows Media Video · WMA")
        #expect(file.durationSeconds == 3.046)
        #expect(file.properties.preroll == 3100)
        #expect(file.streams.map { $0.sampleFormat(firstFrame: nil) } == [nil, nil])
        let plan = ASFPlaybackPlan(tracks: file.streams) { $0.sampleFormat(firstFrame: nil) != nil }
        #expect(plan.refusesPicture && !plan.isPlayable)
    }

    @Test("MPEG-4 and MP3 take the formats an AVI's streams would")
    func formatsByAVIRules() throws {
        let file = try ASFFixtures.open("lavf-mpeg4-mp3.asf")
        #expect(MediaSummary(asf: file).facts == "64×48 · MPEG-4 · MP3")
        guard case let .video(picture)? = file.streams[0].sampleFormat(firstFrame: nil) else {
            Issue.record("no picture format")
            return
        }
        #expect(picture.codec == MediaSampleFormat.code("mp4v"))
        #expect(picture.atoms["esds"] != nil, "the configuration from the format's own bytes")
        guard case let .audio(sound)? = file.streams[1].sampleFormat(firstFrame: nil) else {
            Issue.record("no sound format")
            return
        }
        #expect(sound.formatID == MediaSampleFormat.code(".mp3"))
        #expect(sound.sampleRate == 44100 && sound.channels == 1)
    }

    @Test("the simple index names, per interval past the preroll, the packet a seek starts at")
    func simpleIndex() throws {
        let file = try ASFFixtures.open("minted-features.asf")
        let index = try #require(try file.simpleIndex())
        #expect(index.interval == 500_000 && index.entries.count == 24)
        let preroll = file.prerollNanoseconds
        #expect(index.packet(at: 90_000_000, prerollNanoseconds: preroll) == 0)
        #expect(index.packet(at: 100_000_000, prerollNanoseconds: preroll) == 4)
        #expect(index.packet(at: 60_000_000_000, prerollNanoseconds: preroll) == 4, "past the end")
        #expect(try ASFFixtures.open("lavf-wmav2.wma").simpleIndex() == nil, "sound alone has none")
    }

    @Test("a file cut short has no length, and opens as far as its packets go")
    func cutShort() throws {
        let whole = try ASFFixtures.data("minted-features.asf")
        let file = try ASFFile(source: DataByteSource(whole.prefix(whole.count - 400)))
        #expect(file.durationSeconds == nil)
        #expect(file.packetsEnd == UInt64(whole.count - 400))
    }

    @Test("not ASF, a header cut before the data object, and an object smaller than its header")
    func refusals() throws {
        #expect(throws: ASFError.notASF) {
            try ASFFile(source: DataByteSource(Data("RIFF\0\0\0\0AVI LIST".utf8) + Data(count: 20)))
        }
        let whole = try ASFFixtures.data("minted-features.asf")
        let headerSize = Int(RIFFBytes.uint64(whole, at: 16))
        #expect(throws: ASFError.truncated) {
            try ASFFile(source: DataByteSource(whole.prefix(headerSize + 10)))
        }
        var broken = whole
        broken.replaceSubrange(30 + 16..<30 + 24, with: Data([8, 0, 0, 0, 0, 0, 0, 0]))
        #expect(throws: ASFError.malformed(offset: 30)) {
            try ASFFile(source: DataByteSource(broken))
        }
    }
}
