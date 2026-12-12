import Accelerate
import Foundation
import Testing

@testable import MPEG4Video

/// MPEG-4 Part 2's intra, predicted and B-pictures, quarter-pel and interlacing (PLAN.md §M43 ▸ Slices 2,
/// 3 and 5) against FFmpeg's
/// decoder of the same streams, in its showing order. libavcodec's encoder wrote them from FFmpeg's test patterns (FFmpeg 9.1,
/// `scripts/generate_mpeg4_fixtures.py`), and FFmpeg's decoder wrote the pictures beside them with one
/// thread, as raw 4:2:0 compressed with DEFLATE. Every packet has to decode to its end with nothing concealed.
///
/// The bar is every plane of every picture at 50 dB or better, and no sample more than 3 away.
/// Pictures this flat leave many blocks with a DC alone that falls exactly between two levels, which
/// FFmpeg's default IDCT rounds down and an exact one rounds up, and the difference spreads through
/// the predicted pictures. So FFmpeg's own IDCTs part by as much on these streams. Against its
/// default, its `int` IDCT scored 50.8 to 60.3 dB at worst and its `xvid` one 52.0 to 61.3, up to 3
/// apart, and this decoder 50.8 to 59.8, up to 2 apart (2026-12-08). Footage is held to relations
/// with FFmpeg's own IDCTs instead (`MPEG4FilmTests`).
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
/// - `lavc-bframes-4mv`: 78 × 58, two B-pictures between anchors and every macroblock type in them,
///   and four vectors in the P-pictures, so 18 direct macroblocks take four vectors, at 6.
/// - `lavc-bframes-matrices`: 24000/1001 pictures a second, MPEG quantisation with matrices of its
///   own, and the quantiser moving by 2 within B-pictures.
/// - `lavc-bframes-resync`: video packets of about 40 bytes, so several in a B-picture, with skipped
///   macroblocks at their ends, MPEG quantisation with the default matrices, at 4.
/// - `lavc-qpel-4mv`: 78 × 62, quarter-pel, four vectors in 65 macroblocks, at 4.
/// - `lavc-qpel-bframes`: 78 × 58, quarter-pel B-pictures with every macroblock type, 60 of them in
///   direct mode, at 5.
/// - `lavc-interlaced`: 96 × 64 woven from 50 pictures a second, top field first, field DCT and 97
///   field-predicted macroblocks, at 4.
/// - `lavc-interlaced-bff-alternate`: bottom field first, the alternate vertical scan, MPEG
///   quantisation and 57 field-predicted macroblocks, at 6.
/// - `lavc-interlaced-bframes`: B-pictures with field-predicted macroblocks in all three directions,
///   31 in field direct mode, and four vectors in the P-pictures, at 4.
/// - `lavc-interlaced-qpel-bframes`: 80 × 64, bottom field first, quarter-pel, 11 macroblocks in
///   field direct mode, at 5.
/// - `lavc-field-greys-top` and `lavc-field-greys-bottom`: each field one grey, intra pictures alone,
///   for the player's deinterlacing.
///
/// Every stream uses AC prediction and has a video packet for each of the encoder's two slices.
/// Every one with predicted pictures has both rounding types, and intra and skipped macroblocks in
/// them.
@Suite("MPEG-4 decoder")
struct MPEG4DecoderTests {
    static let fixtures = [
        "lavc-h263-odd", "lavc-4mv-fcode", "lavc-mpeg-quant", "lavc-mpeg-matrices", "lavc-resync",
        "lavc-dquant-cut", "lavc-intra-dquant", "lavc-bframes-4mv", "lavc-bframes-matrices",
        "lavc-bframes-resync", "lavc-qpel-4mv", "lavc-qpel-bframes", "lavc-interlaced",
        "lavc-interlaced-bff-alternate", "lavc-interlaced-bframes", "lavc-interlaced-qpel-bframes",
        "lavc-field-greys-top", "lavc-field-greys-bottom"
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
            self.init(planes: [(lhs.luma, rhs.luma), (lhs.cb, rhs.cb), (lhs.cr, rhs.cr)])
        }

        /// Over each pair of planes, ours and theirs.
        init(planes: [([UInt8], [UInt8])]) {
            for (left, right) in planes {
                guard let (sum, peak) = Self.differences(left, right) else {
                    (decibels, largest) = (0, 255)
                    return
                }
                largest = max(largest, Int(peak))
                if sum > 0 {
                    decibels = min(decibels, 10 * log10(65025 * Double(left.count) / sum))
                }
            }
        }

        /// The sum of the squared differences and the largest one, or `nil` for planes of different
        /// sizes. By vDSP's C functions: a loop of Swift, or vDSP's generic wrappers, took 10 ms a
        /// picture of the film in a Debug build.
        static func differences(_ left: [UInt8], _ right: [UInt8]) -> (sum: Double, peak: Double)? {
            guard left.count == right.count, !left.isEmpty else { return nil }
            let length = vDSP_Length(left.count)
            let scratch = UnsafeMutablePointer<Double>.allocate(capacity: 2 * left.count)
            defer { scratch.deallocate() }
            let other = scratch + left.count
            left.withUnsafeBufferPointer { vDSP_vfltu8D($0.baseAddress!, 1, scratch, 1, length) }
            right.withUnsafeBufferPointer { vDSP_vfltu8D($0.baseAddress!, 1, other, 1, length) }
            vDSP_vsubD(other, 1, scratch, 1, scratch, 1, length)
            var sum = 0.0, peak = 0.0
            vDSP_svesqD(scratch, 1, &sum, length)
            vDSP_maxmgvD(scratch, 1, &peak, length)
            return (sum, peak)
        }
    }

    /// Every picture of a fixture against FFmpeg's, through one decoder.
    static func compare(_ name: String) throws -> (distances: [Distance], decoder: MPEG4Decoder) {
        let stream = try stream(name)
        let decoder = try #require(MPEG4Decoder(configuration: stream.configuration))
        let reference = try reference(name, width: decoder.layer.width, height: decoder.layer.height)
        let pictures = showingOrder(stream.packets, decoder)
        try #require(
            pictures.count == reference.count,
            "\(pictures.count) against \(reference.count)"
        )
        return (zip(pictures, reference).map(Distance.init), decoder)
    }

    /// The pictures `decoder` makes of `packets`, in the order FFmpeg gives them: each I- or
    /// P-picture held back until the next one is decoded, each B-picture at once.
    static func showingOrder(_ packets: [[UInt8]], _ decoder: MPEG4Decoder) -> [MPEG4Picture] {
        var shown: [MPEG4Picture] = []
        var held: MPEG4Picture?
        for packet in packets {
            guard let picture = decoder.decode(packet) else { continue }
            if codingType(packet) == 2 {
                shown.append(picture)
            } else {
                if let held { shown.append(held) }
                held = picture
            }
        }
        if let held { shown.append(held) }
        return shown
    }

    /// The packet's `vop_coding_type`: 0 to 3 for I, P, B and S, or nil without a plane.
    static func codingType(_ packet: [UInt8]) -> Int? {
        var index = 0
        while index + 4 < packet.count {
            if packet[index] == 0, packet[index + 1] == 0, packet[index + 2] == 1,
               packet[index + 3] == 0xB6 {
                return Int(packet[index + 4] >> 6)
            }
            index += 1
        }
        return nil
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

    /// A layer header libavcodec wrote with data partitioning, which the decoder does not read.
    @Test("A layer with a tool the decoder does not read names it")
    func unsupported() throws {
        let configuration = try #require(
            Self.bytes("000001b001000001b58913000001000000012000c48d8800cd0204061451")
        )
        let layer = try #require(MPEG4Layer(configuration: configuration))
        #expect(
            layer.unsupportedTool?.contains("data partitioning") == true,
            "\(layer.unsupportedTool ?? "none")"
        )
        #expect(!MPEG4Decoder.supports(configuration: configuration))
        #expect(MPEG4Decoder(configuration: configuration) == nil)
    }

    /// Layer headers libavcodec wrote with interlacing and with quarter-pel, which the decoder
    /// refused before it read them.
    @Test(
        "A layer with interlacing or quarter-pel is read and decoded",
        arguments: [
            ("000001b001000001b58913000001000000012000c48d8800cd0204061c43", true, false),
            ("000001b0f1000001b5a913000001000000012008d48d8800cd02040614303f", false, true)
        ]
    )
    func fieldsAndQuarterSamples(header: String, interlaced: Bool, quarterPel: Bool) throws {
        let configuration = try #require(Self.bytes(header))
        let layer = try #require(MPEG4Layer(configuration: configuration))
        #expect(layer.unsupportedTool == nil, "\(layer.unsupportedTool ?? "none")")
        #expect(layer.interlaced == interlaced && layer.quarterPel == quarterPel)
        #expect(MPEG4Decoder.supports(configuration: configuration))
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
