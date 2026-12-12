import Foundation

@testable import DirnexCore

/// Writes PGS segments for the tests (PLAN.md §M45 ▸ Slice 8), from docs/PGS-SUBTITLES.md.
enum PGS {
    /// One object placed on the frame, and what of it shows.
    struct Placed {
        var object = 0
        var x = 0
        var y = 0
        var crop: [Int]?
    }

    static let epochStart: UInt8 = 0x80
    static let normal: UInt8 = 0

    static func two(_ value: Int) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    static func segment(_ kind: UInt8, _ body: [UInt8] = []) -> [UInt8] {
        [kind] + two(body.count) + body
    }

    /// What a set shows: `placed` on a frame of `size`, or nothing, which clears the screen.
    static func composition(
        _ number: Int = 0,
        state: UInt8 = epochStart,
        size: (Int, Int) = (1920, 1080),
        palette: UInt8 = 0,
        showing placed: [Placed] = []
    ) -> [UInt8] {
        var body = two(size.0) + two(size.1) + [0x10] + two(number)
        body += [state, 0, palette, UInt8(placed.count)]
        for one in placed {
            body += two(one.object) + [0, one.crop == nil ? 0 : 0x80] + two(one.x) + two(one.y)
            body += (one.crop ?? []).flatMap(two)
        }
        return segment(0x16, body)
    }

    /// `entries` are an index, then luma, Cr, Cb and opacity.
    static func palette(_ number: UInt8 = 0, _ entries: [[UInt8]] = [[1, 235, 128, 128, 255]]) -> [
        UInt8
    ] {
        segment(0x14, [number, 0] + entries.flatMap(\.self))
    }

    /// The first part of an object, or the whole of it: `data` of the `total` it comes to.
    static func object(
        _ number: Int = 0,
        size: (Int, Int),
        total: Int? = nil,
        _ data: [UInt8]
    ) -> [UInt8] {
        let stated = (total ?? data.count) + 4
        let place: UInt8 = total == nil ? 0xC0 : 0x80
        return segment(
            0x15,
            two(number) + [0, place, UInt8(stated >> 16)] + two(stated & 0xFFFF) + two(size.0)
                + two(size.1) + data
        )
    }

    /// A later part of object 0.
    static func more(_ data: [UInt8]) -> [UInt8] {
        segment(0x15, [0, 0, 0, 0x40] + data)
    }

    static let end = segment(0x80)

    /// A line two pixels wide and one high, in the palette's colour 1, as a whole set's segments.
    static func line(_ number: Int = 0, at x: Int = 0) -> [[UInt8]] {
        [
            composition(number, showing: [Placed(x: x)]), segment(0x17, [0]), palette(),
            object(size: (2, 1), [1, 1, 0, 0]), end
        ]
    }

    /// A set that clears the screen.
    static func clear(_ number: Int = 0) -> [[UInt8]] {
        [composition(number, state: normal), segment(0x17, [0]), end]
    }

    static func packet(_ segments: [[UInt8]], at time: Int64, track: UInt64 = 2) -> MediaPacket {
        MediaPacket(
            track: track,
            time: time,
            duration: nil,
            data: Data(segments.flatMap(\.self)),
            isKeyframe: true,
            frameCount: nil,
            isPreroll: false
        )
    }

    /// The decoder once it has taken `segments`.
    static func decoder(_ segments: [[UInt8]]) -> PGSDecoder {
        var decoder = PGSDecoder()
        for segment in PGSSegment.segments(of: Data(segments.flatMap(\.self))) {
            decoder.take(segment)
        }
        return decoder
    }

    /// What `composition` shows of `segments`.
    static func picture(_ composition: [UInt8], of segments: [[UInt8]]) -> SubtitlePicture? {
        PGSComposition(Array(composition.dropFirst(3))).flatMap { decoder(segments).picture($0) }
    }
}

extension MKV {
    /// `bytes` as a zlib stream (RFC 1950): Foundation gives the DEFLATE inside it.
    static func zlib(_ bytes: [UInt8]) -> [UInt8] {
        // swiftlint:disable:next force_try
        let deflated = try! (Data(bytes) as NSData).compressed(using: .zlib) as Data
        var (low, high) = (UInt32(1), UInt32(0))
        for byte in bytes {
            low = (low + UInt32(byte)) % 65521
            high = (high + low) % 65521
        }
        let sum = high << 16 | low
        return [0x78, 0x9C] + deflated + (0..<4).map { UInt8(
            truncatingIfNeeded: sum >> (24 - 8 * $0)
        ) }
    }
}
