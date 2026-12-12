import Foundation
import Testing

@testable import DirnexCore
@testable import MPEG4Video

/// The core's MPEG-4 decoder as the player meets it (PLAN.md §M43 ▸ Slice 4): a track's format, its
/// packets, and pictures written into the two-plane buffers Core Video hands out. What the pictures
/// hold is `MPEG4DecoderTests`'s business; this checks they arrive whole and where they belong.
@Suite("MPEG-4 decoder for the player")
struct MPEG4VisualDecoderTests {
    typealias Fixtures = MPEG4DecoderTests

    /// The format a container gives a stream of the fixture `name`: `mp4v`, its headers in an `esds`.
    static func format(_ name: String) throws -> MediaSampleFormat.Video {
        let stream = try Fixtures.stream(name)
        return .init(
            codec: MediaSampleFormat.code("mp4v"),
            width: 0,
            height: 0,
            atoms: ["esds": MPEG4Visual.esds(configuration: Data(stream.configuration))]
        )
    }

    /// The fixture's packets as a demuxer hands them over, 40 ms apart.
    static func packets(_ name: String) throws -> [MediaPacket] {
        try Fixtures.stream(name).packets.enumerated().map { index, data in
            MediaPacket(
                track: 1,
                time: Int64(index) * 40_000_000,
                duration: 40_000_000,
                data: Data(data),
                isKeyframe: false,
                frameCount: nil,
                isPreroll: false
            )
        }
    }

    @Test("the headers come back out of the 3GP's own esds and out of one made here")
    func configurationFromESDS() throws {
        let headers = MPEG4VisualTests.xvidHeaders
        #expect(MPEG4Visual.headers(esds: MPEG4VisualTests.xvidESDS) == headers)
        #expect(MPEG4Visual.headers(esds: MPEG4Visual.esds(configuration: headers)) == headers)
        let fixture = Data(try Fixtures.stream("lavc-bframes-matrices").configuration)
        #expect(MPEG4Visual.headers(esds: MPEG4Visual.esds(configuration: fixture)) == fixture)
    }

    @Test("an ES descriptor's optional fields and one-byte sizes are read past")
    func descriptorFlags() {
        // ES_ID 1, then the dependency, URL and clock flags: a stream it depends on, a 3-byte URL and
        // a clock stream; a configuration descriptor with its 13 bytes and the information, all with
        // one-byte sizes.
        let info: [UInt8] = [0, 0, 1, 0xB0, 0xF1]
        let config: [UInt8] = [0x04, 13 + 2 + 5, 0x20, 0x11] + [UInt8](repeating: 0, count: 11)
            + [0x05, 5] + info
        let body: [UInt8] = [0, 1, 0xE0, 0, 2, 3, 0x61, 0x62, 0x63, 0, 3] + config
        let atom = Data([0, 0, 0, 0, 0x03, UInt8(body.count)] + body)
        #expect(MPEG4Visual.headers(esds: atom) == Data(info))
    }

    @Test(
        "an esds cut short, or with another descriptor where one is expected, gives nothing",
        arguments: [4, 10, 20, 30]
    )
    func damagedDescriptor(length: Int) {
        let whole = MPEG4Visual.esds(configuration: MPEG4VisualTests.xvidHeaders)
        #expect(MPEG4Visual.headers(esds: whole.prefix(length)) == nil)
        var retagged = [UInt8](whole)
        retagged[4] = 0x04
        #expect(MPEG4Visual.headers(esds: Data(retagged)) == nil)
    }

    @Test("it takes mp4v whose layer the core reads, and nothing else")
    func whatItDecodes() throws {
        let matrices = try Self.format("lavc-bframes-matrices")
        #expect(MPEG4VisualDecoder.decodes(matrices))
        #expect(MPEG4VisualDecoder(matrices) != nil)
        var avc = matrices
        avc.codec = MediaSampleFormat.code("avc1")
        #expect(!MPEG4VisualDecoder.decodes(avc))
        var bare = matrices
        bare.atoms = [:]
        #expect(!MPEG4VisualDecoder.decodes(bare) && MPEG4VisualDecoder(bare) == nil)
        // libavcodec's layer with data partitioning, which `MPEG4DecoderTests` names a tool of.
        let partitioned = try #require(
            Fixtures.bytes("000001b001000001b58913000001000000012000c48d8800cd0204061451")
        )
        var refused = matrices
        refused.atoms = ["esds": MPEG4Visual.esds(configuration: Data(partitioned))]
        #expect(!MPEG4VisualDecoder.decodes(refused) && MPEG4VisualDecoder(refused) == nil)
    }

    @Test(
        "each packet gives the picture the decoder itself gives, in the file's order",
        arguments: ["lavc-bframes-4mv", "lavc-bframes-matrices"]
    )
    func picturesInFileOrder(name: String) throws {
        let player = try #require(MPEG4VisualDecoder(try Self.format(name)))
        let stream = try Fixtures.stream(name)
        let own = try #require(MPEG4Decoder(configuration: stream.configuration))
        var count = 0
        for (packet, data) in zip(try Self.packets(name), stream.packets) {
            let expected = own.decode(data)
            let picture = player.decode(packet)
            #expect((picture == nil) == (expected == nil))
            if let picture, let expected {
                #expect(picture.luma == expected.luma && picture.cb == expected.cb)
                #expect(picture.cr == expected.cr)
                count += 1
            }
        }
        #expect(count == stream.packets.count, "every packet of a stream from its start decodes")
        #expect(player.concealedMacroblocks == 0)
    }

    @Test("after reset() the B-pictures before the next pair of references give nothing")
    func resetForASeek() throws {
        let name = "lavc-bframes-4mv"
        let player = try #require(MPEG4VisualDecoder(try Self.format(name)))
        let packets = try Self.packets(name)
        let kinds = try Fixtures.stream(name).packets.map(Fixtures.codingType)
        // The second group's key picture, then the B-pictures shown before it.
        let key = try #require(kinds.indices.dropFirst().first { kinds[$0] == 0 })
        for packet in packets.prefix(key) {
            _ = player.decode(packet)
        }
        #expect(kinds[key + 1] == 2 && kinds[key + 2] == 2)
        player.reset()
        #expect(player.decode(packets[key]) != nil)
        #expect(player.decode(packets[key + 1]) == nil, "its past reference is from before the seek")
        #expect(player.decode(packets[key + 2]) == nil)
        #expect(player.decode(packets[key + 3]) != nil, "the P-picture after it")
        #expect(player.decode(packets[key + 4]) != nil, "and a B-picture with both references")
    }

    @Test("a picture is written into two planes with padded rows, each row's padding left alone")
    func writesBiplanar() throws {
        let name = "lavc-bframes-4mv"
        let player = try #require(MPEG4VisualDecoder(try Self.format(name)))
        let picture = try #require(player.decode(try Self.packets(name)[0]))
        #expect((picture.width, picture.height) == (78, 58))
        let (chromaWidth, chromaHeight) = (39, 29)
        let (lumaRow, chromaRow) = (picture.width + 10, 2 * chromaWidth + 6)
        var luma = [UInt8](repeating: 0xEE, count: lumaRow * picture.height)
        var chroma = [UInt8](repeating: 0xEE, count: chromaRow * chromaHeight)
        luma.withUnsafeMutableBytes { lumaBytes in
            chroma.withUnsafeMutableBytes { chromaBytes in
                picture.write(
                    luma: lumaBytes.baseAddress!,
                    lumaRowBytes: lumaRow,
                    chroma: chromaBytes.baseAddress!,
                    chromaRowBytes: chromaRow
                )
            }
        }
        for row in 0..<picture.height {
            let written = luma[row * lumaRow..<(row + 1) * lumaRow]
            #expect(Array(written.prefix(picture.width)) == Array(
                picture.luma[row * picture.width..<(row + 1) * picture.width]
            ))
            #expect(written.suffix(10).allSatisfy { $0 == 0xEE })
        }
        for row in 0..<chromaHeight {
            let written = Array(chroma[row * chromaRow..<(row + 1) * chromaRow])
            let cb = picture.cb[row * chromaWidth..<(row + 1) * chromaWidth]
            let cr = picture.cr[row * chromaWidth..<(row + 1) * chromaWidth]
            #expect(
                Array(stride(from: 0, to: 2 * chromaWidth, by: 2).map { written[$0] }) == Array(cb)
            )
            #expect(
                Array(stride(from: 1, to: 2 * chromaWidth, by: 2).map { written[$0] }) == Array(cr)
            )
            #expect(written.suffix(6).allSatisfy { $0 == 0xEE })
        }
    }

    @Test("its colours are the format's, else guessed for a standard-definition picture")
    func colours() throws {
        var format = try Self.format("lavc-bframes-matrices")
        // 96 × 64, stating no colours, as Lavc and Xvid leave them: NTSC's primaries, BT.601's
        // matrix and curve.
        #expect(MPEG4VisualDecoder(format)?.colour == .init(primaries: 6, transfer: 6, matrix: 6))
        format.colour = .init(primaries: 1, transfer: 1, matrix: 1)
        #expect(MPEG4VisualDecoder(format)?.colour == .init(primaries: 1, transfer: 1, matrix: 1))
    }
}
