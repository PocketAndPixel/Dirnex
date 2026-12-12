import Foundation

/// PGS tracks for the films `writeFilm` makes (PLAN.md §M45 ▸ Slice 8), laid out as mkvmerge 6.8 laid
/// out most of the films on this Mac: a block for each segment, behind zlib, with a duration of 0.
extension MatroskaFixtures {
    /// A picture on a 1920 × 1080 frame from `start` to `end`, in milliseconds, when the screen is
    /// cleared: a box of one colour, whose place tells it from the others.
    struct Picture {
        let start: Int
        let end: Int
        var x = 480
        var y = 900
        var width = 960
        var height = 90
        /// Luma, Cr and Cb: white unless given.
        var color: [UInt8] = [235, 128, 128]
    }

    /// The blocks of `pictures`: a set that shows each, and one that clears it.
    nonisolated static func packets(_ pictures: [Picture]) throws -> [Packet] {
        try pictures.enumerated().flatMap { index, picture in
            let cleared = [segment(0x16, frame + two(2 * index + 1) + [0, 0, 0, 0]), window, end]
            return try segments(showing: picture, number: 2 * index).map {
                Packet(data: try zlib($0), milliseconds: picture.start, duration: 0)
            } + cleared.map {
                Packet(data: try zlib($0), milliseconds: picture.end, duration: 0)
            }
        }
    }

    /// The segments of the set that shows `picture`.
    nonisolated static func segments(showing picture: Picture, number: Int) -> [[UInt8]] {
        [
            placed(picture, number: number),
            window,
            segment(0x14, [0, 0, 1] + picture.color + [255]),
            segment(0x15, box(picture)),
            end
        ]
    }

    /// The composition that puts `picture`'s box on the frame, which in a set that does not start afresh
    /// is one sent before.
    nonisolated static func placed(_ picture: Picture, number: Int, afresh: Bool = true) -> [UInt8] {
        let state: UInt8 = afresh ? 0x80 : 0
        let place = two(picture.x) + two(picture.y)
        return segment(0x16, frame + two(number) + [state, 0, 0, 1, 0, 0, 0, 0] + place)
    }

    /// The end of a set.
    nonisolated static var end: [UInt8] { segment(0x80, []) }

    /// A window over the whole frame, which nothing here reads.
    nonisolated private static var window: [UInt8] {
        segment(0x17, [1, 0, 0, 0, 0, 0] + two(1920) + two(1080))
    }

    /// 1920 × 1080, and the frame rate byte nothing reads.
    nonisolated private static var frame: [UInt8] { two(1920) + two(1080) + [0x10] }

    /// Object 0, whole: `picture`'s box in the palette's colour 1, a run to a row.
    nonisolated private static func box(_ picture: Picture) -> [UInt8] {
        let width = two(picture.width)
        let row: [UInt8] = [0, 0xC0 | width[0], width[1], 1, 0, 0]
        let data = Array(repeating: row, count: picture.height).flatMap(\.self)
        return [0, 0, 0, 0xC0, 0] + two(data.count + 4) + width + two(picture.height) + data
    }

    nonisolated private static func two(_ value: Int) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    nonisolated private static func segment(_ kind: UInt8, _ body: [UInt8]) -> [UInt8] {
        [kind] + two(body.count) + body
    }

    /// `bytes` as a zlib stream, around the DEFLATE Foundation writes.
    nonisolated private static func zlib(_ bytes: [UInt8]) throws -> Data {
        var (low, high) = (UInt32(1), UInt32(0))
        for byte in bytes {
            low = (low + UInt32(byte)) % 65521
            high = (high + low) % 65521
        }
        let deflated = try (Data(bytes) as NSData).compressed(using: .zlib) as Data
        return Data([0x78, 0x9C]) + deflated + Data(two(Int(high)) + two(Int(low)))
    }
}
