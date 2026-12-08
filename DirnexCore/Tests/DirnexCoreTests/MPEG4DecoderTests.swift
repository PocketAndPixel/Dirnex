import Foundation
import Testing

@testable import MPEG4Video

/// MPEG-4 Part 2's intra and predicted pictures (PLAN.md §M43 ▸ Slice 2) against FFmpeg's decoder of
/// the same streams. libavcodec's encoder wrote them from FFmpeg's test patterns (FFmpeg 9.1,
/// `scripts/generate_mpeg4_fixtures.py`), and FFmpeg's decoder wrote the pictures beside them, as raw
/// 4:2:0 compressed with DEFLATE. Every packet has to decode to its end with nothing concealed.
///
/// The bar is every plane of every picture at 50 dB or better, and no sample more than 3 away.
/// Pictures this flat leave many blocks with a DC alone that falls exactly between two levels, which
/// FFmpeg's default IDCT rounds down and an exact one rounds up, and the difference spreads through
/// the predicted pictures. So FFmpeg's own IDCTs part by as much on these streams. Against its
/// default, its `int` IDCT scored 50.8 to 60.3 dB at worst and its `xvid` one 52.0 to 61.3, up to 3
/// apart, and this decoder 50.8 to 59.8, up to 2 apart (2026-12-08). The 55 dB of §M43 is for
/// footage, where they clear it.
///
/// What each stream holds, by FFmpeg's `-debug mb_type+qp+pict`:
/// - `lavc-h263-odd`: 50 × 38, H.263 quantisation at 2, two key pictures, f_code 1 and 2.
/// - `lavc-4mv-fcode`: four vectors in 10 macroblocks, f_code up to 3, at 7.
/// - `lavc-mpeg-quant`: MPEG quantisation with the default matrices, at 12.
/// - `lavc-mpeg-matrices`: MPEG quantisation with matrices of its own, at 26.
/// - `lavc-resync`: video packets of about 60 bytes, so several in a picture, at 5.
/// - `lavc-dquant-cut`: the quantiser moving between 2 and 9 within pictures, and a cut halfway, so
///   predicted pictures full of intra macroblocks.
/// - `lavc-intra-dquant`: intra pictures alone, the quantiser moving between 2 and 14 within them,
///   so AC prediction rescales what it borrows from a neighbour.
///
/// Every stream uses AC prediction and has a video packet for each of the encoder's two slices.
/// Every one with predicted pictures has both rounding types, and intra and skipped macroblocks in
/// them.
@Suite("MPEG-4 decoder")
struct MPEG4DecoderTests {
    static let fixtures = [
        "lavc-h263-odd", "lavc-4mv-fcode", "lavc-mpeg-quant", "lavc-mpeg-matrices", "lavc-resync",
        "lavc-dquant-cut", "lavc-intra-dquant"
    ]

    /// A raw stream cut into what the decoder takes: everything before the first plane, then one
    /// packet a plane, each beginning after the previous plane's data, so a group or layer header
    /// travels with the plane after it.
    struct Stream {
        let configuration: [UInt8]
        let packets: [[UInt8]]

        init(_ bytes: [UInt8]) {
            var codes: [Int] = []
            var index = 0
            while index + 3 < bytes.count {
                if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1 {
                    codes.append(index)
                    index += 3
                } else {
                    index += 1
                }
            }
            let planes = codes.filter { bytes[$0 + 3] == 0xB6 }
            configuration = Array(bytes[..<(planes.first ?? bytes.count)])
            var packets: [[UInt8]] = []
            var start = 0
            for plane in planes {
                let end = codes.first { $0 > plane } ?? bytes.count
                packets.append(Array(bytes[start..<end]))
                start = end
            }
            self.packets = packets
        }
    }

    static func stream(_ name: String) throws -> Stream {
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: "m4v",
                subdirectory: "Fixtures/MPEG4"
            )
        )
        return try Stream([UInt8](Data(contentsOf: url)))
    }

    /// FFmpeg's pictures, in order, for a stream of `width` × `height`.
    static func reference(_ name: String, width: Int, height: Int) throws -> [MPEG4Picture] {
        let url = try #require(
            Bundle.module.url(
                forResource: name,
                withExtension: "yuv.deflate",
                subdirectory: "Fixtures/MPEG4"
            )
        )
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        let lumaSize = width * height, chromaSize = chromaWidth * chromaHeight
        let size = lumaSize + 2 * chromaSize
        try #require(raw.count % size == 0)
        let bytes = [UInt8](raw)
        return stride(from: 0, to: bytes.count, by: size).map { start in
            MPEG4Picture(
                width: width,
                height: height,
                luma: Array(bytes[start..<start + lumaSize]),
                cb: Array(bytes[start + lumaSize..<start + lumaSize + chromaSize]),
                cr: Array(bytes[start + lumaSize + chromaSize..<start + size])
            )
        }
    }

    /// How far apart two pictures are: the worst plane's peak signal to noise in dB (infinity when
    /// they are the same), and the largest difference of any sample.
    struct Distance {
        var decibels = Double.infinity
        var largest = 0

        init(_ lhs: MPEG4Picture, _ rhs: MPEG4Picture) {
            for (left, right) in [(lhs.luma, rhs.luma), (lhs.cb, rhs.cb), (lhs.cr, rhs.cr)] {
                var sum = 0
                for index in left.indices {
                    let difference = abs(Int(left[index]) - Int(right[index]))
                    sum += difference * difference
                    largest = max(largest, difference)
                }
                if sum > 0 {
                    decibels = min(decibels, 10 * log10(65025 * Double(left.count) / Double(sum)))
                }
            }
        }
    }

    /// Every picture of a fixture against FFmpeg's, through one decoder.
    static func compare(_ name: String) throws -> (distances: [Distance], decoder: MPEG4Decoder) {
        let stream = try stream(name)
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        let reference = try reference(name, width: decoder.layer.width, height: decoder.layer.height)
        try #require(reference.count == stream.packets.count)
        let distances = try zip(stream.packets, reference).map { packet, expected in
            try Distance(#require(decoder.decode(packet)), expected)
        }
        return (distances, decoder)
    }

    @Test("Every picture matches FFmpeg's", arguments: fixtures)
    func matchesFFmpeg(name: String) throws {
        let (distances, decoder) = try Self.compare(name)
        let summary = distances.map { "\(($0.decibels * 10).rounded() / 10) dB, \($0.largest)" }
        #expect(distances.allSatisfy { $0.decibels >= 50 && $0.largest <= 3 }, "\(summary)")
        #expect(decoder.concealedMacroblocks == 0)
    }

    @Test("A layer's size, quantisation and matrices are read from its header")
    func layer() throws {
        let odd = try #require(MPEG4Layer(configuration: Self.stream("lavc-h263-odd").configuration))
        #expect((odd.width, odd.height) == (50, 38))
        #expect((odd.macroblockColumns, odd.macroblockRows) == (4, 3))
        #expect(odd.objectType == 1 && odd.lowDelay == true && !odd.mpegQuantisation)
        #expect(odd.unsupportedTool == nil && !odd.resyncMarkersDisabled)

        let standard = try #require(
            MPEG4Layer(configuration: Self.stream("lavc-mpeg-quant").configuration)
        )
        #expect(standard.mpegQuantisation)
        #expect(Array(standard.intraMatrix[1...]) == Array(MPEG4Tables.defaultIntraMatrix[1...]))
        #expect(standard.interMatrix == MPEG4Tables.defaultInterMatrix)

        // The script's matrices, in raster order: they differ along rows and along columns.
        let own = try #require(
            MPEG4Layer(configuration: Self.stream("lavc-mpeg-matrices").configuration)
        )
        #expect(own.mpegQuantisation)
        let intra: [Int32] = (1..<64).map { (index: Int) -> Int32 in Int32(
            10 + index / 8 * 3 + index % 8
        ) }
        let inter: [Int32] = (0..<64).map { (index: Int) -> Int32 in Int32(
            14 + index / 8 + index % 8 * 2
        ) }
        #expect(Array(own.intraMatrix[1...]) == intra)
        #expect(own.interMatrix == inter)
    }

    /// Layer headers libavcodec wrote with a tool the decoder does not read, and one with B-pictures,
    /// which it reads but does not decode yet.
    @Test(
        "A layer with a tool the decoder does not read names it",
        arguments: [
            ("000001b001000001b58913000001000000012000c48d8800cd0204061c43", "interlacing"),
            ("000001b0f1000001b5a913000001000000012008d48d8800cd02040614303f", "quarter-pel"),
            ("000001b001000001b58913000001000000012000c48d8800cd0204061451", "data partitioning")
        ]
    )
    func unsupported(header: String, tool: String) throws {
        let configuration = try #require(Self.bytes(header))
        let layer = try #require(MPEG4Layer(configuration: configuration))
        #expect(layer.unsupportedTool?.contains(tool) == true, "\(layer.unsupportedTool ?? "none")")
        #expect(!MPEG4Decoder.supports(configuration: configuration))
        #expect(MPEG4Decoder(configuration: configuration) == nil)
    }

    @Test("A layer that allows B-pictures says so")
    func bidirectionalLayer() throws {
        let configuration = try #require(
            Self.bytes("000001b0f1000001b5a913000001000000012008d48d0800cd02040614103f")
        )
        let layer = try #require(MPEG4Layer(configuration: configuration))
        #expect(layer.lowDelay == false && layer.objectType == 17 && layer.unsupportedTool == nil)
    }

    static func bytes(_ hex: String) -> [UInt8]? {
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        return bytes
    }
}
