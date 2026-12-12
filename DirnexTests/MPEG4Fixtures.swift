import Foundation
import Testing

/// MPEG-4 Part 2 with B-pictures for the player's tests (PLAN.md §M43 ▸ Slice 4). No encoder on this
/// Mac writes it, so the stream is the core's own fixture, which libavcodec wrote, read from where it
/// lies as `QuickViewDTSTests` reads its DTS, and FFmpeg's pictures of it lie beside it
/// (`scripts/generate_mpeg4_fixtures.py`).
///
/// `lavc-bframes-matrices`: 96 × 64 at 24000/1001 pictures a second, two B-pictures between anchors,
/// MPEG quantisation with matrices of its own, open groups of 12, 30 pictures. And for Slice 5's
/// deinterlacing, `lavc-field-greys-top` and `lavc-field-greys-bottom`: 96 × 64 at 25 interlaced
/// pictures a second, top field first and bottom field first, 5 intra pictures each, every field one
/// grey: the first of picture `k` shown 40 + 16k, the second 200 − 16k.
enum MPEG4Fixtures {
    nonisolated static let width = 96
    nonisolated static let height = 64
    nonisolated static let count = 30

    /// A stream of the core's fixtures, with its count and its pictures' length, `scale` / `rate`
    /// seconds.
    struct Clip: Sendable, CustomTestStringConvertible {
        let name: String
        let count: Int
        let scale: Int
        let rate: Int

        nonisolated static let bidirectional = Clip(
            name: "lavc-bframes-matrices", count: 30, scale: 1001, rate: 24000
        )
        nonisolated static let greysTopFirst = Clip(
            name: "lavc-field-greys-top", count: 5, scale: 1, rate: 25
        )
        nonisolated static let greysBottomFirst = Clip(
            name: "lavc-field-greys-bottom", count: 5, scale: 1, rate: 25
        )

        var testDescription: String {
            name
        }
    }

    nonisolated private static let directory = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(
            path: "DirnexCore/Tests/DirnexCoreTests/Fixtures/MPEG4"
        )

    /// The stream cut as a file stores it: the headers before the first plane, and one packet a plane
    /// in decoding order, each beginning after the plane before, so the headers and each group header
    /// travel with the plane after them; with each plane's coding type and the place it is shown at.
    struct Stream {
        let configuration: Data
        let packets: [Data]
        /// 0 for an intra plane, 1 predicted, 2 bidirectional.
        let types: [Int]
        let showing: [Int]
    }

    nonisolated static func stream(_ clip: Clip = .bidirectional) throws -> Stream {
        let bytes = try [UInt8](Data(contentsOf: directory.appending(path: "\(clip.name).m4v")))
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
        var packets: [Data] = []
        var start = 0
        for plane in planes {
            let end = codes.first { $0 > plane } ?? bytes.count
            packets.append(Data(bytes[start..<end]))
            start = end
        }
        let types = planes.map { Int(bytes[$0 + 4] >> 6) }
        // Each anchor is shown once the next anchor is decoded, each B-picture at once.
        var showing = [Int](repeating: 0, count: types.count)
        var next = 0
        var held: Int?
        for (plane, type) in types.enumerated() {
            if type == 2 {
                showing[plane] = next
            } else {
                if let held { showing[held] = next } else { next -= 1 }
                held = plane
            }
            next += 1
        }
        if let held { showing[held] = next }
        return Stream(
            configuration: Data(bytes[..<planes[0]]),
            packets: packets,
            types: types,
            showing: showing
        )
    }

    /// One of FFmpeg's pictures, each plane packed.
    struct Picture {
        let luma: [UInt8]
        let cb: [UInt8]
        let cr: [UInt8]
    }

    /// FFmpeg's pictures of the stream, in showing order.
    nonisolated static func pictures() throws -> [Picture] {
        let url = directory.appending(path: "lavc-bframes-matrices.yuv.deflate")
        let raw = try [UInt8]((Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data)
        let (lumaSize, chromaSize) = (width * height, width * height / 4)
        return stride(from: 0, to: raw.count, by: lumaSize + 2 * chromaSize).map { start in
            Picture(
                luma: Array(raw[start..<start + lumaSize]),
                cb: Array(raw[start + lumaSize..<start + lumaSize + chromaSize]),
                cr: Array(raw[start + lumaSize + chromaSize..<start + lumaSize + 2 * chromaSize])
            )
        }
    }

    /// Where picture `index` is shown, in nanoseconds, at 24000/1001 a second.
    nonisolated static func time(_ index: Int) -> Int64 {
        Int64(index) * 1_001_000_000_000 / 24000
    }

    /// An AVI as Xvid's tools write one: an `XVID` stream at the clip's rate, one plane a chunk in
    /// decoding order, the headers in the first, and an `idx1` marking the key pictures.
    nonisolated static func writeAVI(to url: URL, _ clip: Clip = .bidirectional) throws {
        let stream = try stream(clip)
        let format = AVIFixtures.le32(40) + AVIFixtures.le32(width) + AVIFixtures.le32(height)
            + AVIFixtures.le16(1) + AVIFixtures.le16(24) + Array("XVID".utf8)
            + AVIFixtures.le32(width * height * 3) + [UInt8](repeating: 0, count: 16)
        try AVIFixtures.write([AVIFixtures.Stream(
            handler: "XVID",
            scale: UInt32(clip.scale),
            rate: UInt32(clip.rate),
            format: format,
            chunks: zip(stream.packets, stream.types).enumerated().map { index, plane in
                AVIFixtures.Chunk(
                    data: plane.0,
                    isKey: plane.1 == 0,
                    seconds: Double(index * clip.scale) / Double(clip.rate)
                )
            }
        )], to: url)
    }

    /// A Matroska file as mkvmerge writes one: `V_MPEG4/ISO/ASP` with the headers as its private data
    /// and not in the first block, the blocks in decoding order, each timed when it is shown to the
    /// millisecond, and a cluster at each key picture.
    nonisolated static func writeMatroska(to url: URL, _ clip: Clip = .bidirectional) throws {
        let stream = try stream(clip)
        let packets = stream.packets.indices.map { plane in
            MatroskaFixtures.Packet(
                data: plane == 0 ? stream.packets[0].dropFirst(stream.configuration.count) : stream
                    .packets[plane],
                milliseconds: Int(
                    (Double(stream.showing[plane] * clip.scale * 1000) / Double(clip.rate)).rounded()
                ),
                isKeyframe: stream.types[plane] == 0
            )
        }
        var track = MatroskaFixtures.Track(
            number: 1,
            isVideo: true,
            codecID: "V_MPEG4/ISO/ASP",
            codecPrivate: stream.configuration,
            packets: packets
        )
        track.width = width
        track.height = height
        try MatroskaFixtures.write(
            [track],
            duration: Double(clip.count * clip.scale) / Double(clip.rate),
            inFileOrder: true,
            to: url
        )
    }
}
