import Foundation

/// A picture to write as a song's front cover (PLAN.md §M46 ▸ Slice 10): a JPEG or a PNG, its bytes as its
/// file has them, never encoded again, with what its own header says of it.
///
/// **The size comes from the picture itself**, a JPEG's frame header (`SOF`) and a PNG's `IHDR`, since a
/// FLAC `PICTURE` block states it: its width, height, bits per pixel and, for a PNG with a palette, how many
/// colours, reckoned as libFLAC's `metaflac` does. ID3 and MP4 state none of it.
///
/// **Only JPEG and PNG**, which every reader tried takes in every form (probed 2026-12-18). Every cover on
/// the development Mac's share is a JPEG, and so is every picture kept beside its songs but a few PNGs.
public struct SoundCover: Equatable, Sendable {
    public enum Format: Equatable, Sendable {
        case jpeg
        case png
    }

    public let data: Data
    public let format: Format
    public let width: Int
    public let height: Int
    /// Bits per pixel, as FLAC states it: a JPEG's sample precision times its components, a PNG's bit depth
    /// times its samples, and 24 for a PNG with a palette.
    public let depth: Int
    /// How many colours a PNG's palette holds, 0 for any other picture.
    public let colors: Int

    /// The largest picture written: a FLAC block holds 16 MiB less a byte, the picture's head included.
    /// The share's largest cover is 7.2 MB, and so is the largest picture kept beside its songs.
    public static let limit = 16_000_000

    /// The picture in `data`, or `nil` where it is not a JPEG or a PNG whose header gives its size, or is
    /// larger than ``limit``.
    public init?(data: Data) {
        guard !data.isEmpty, data.count <= Self.limit else { return nil }
        let bytes = [UInt8](data)
        guard let head = Self.jpeg(bytes) ?? Self.png(bytes), head.width > 0, head.height > 0 else {
            return nil
        }
        self.data = data
        format = head.format
        width = head.width
        height = head.height
        depth = head.depth
        colors = head.colors
    }

    /// The MIME type every form names it by.
    public var mimeType: String {
        switch format {
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        }
    }

    /// The type of the MP4 `data` box that holds it: 13 for a JPEG, 14 for a PNG. A box of type 0 is read by
    /// AVFoundation but not by FFmpeg, nor by Dirnex (probed 2026-12-18).
    var mp4DataType: UInt32 {
        format == .jpeg ? 13 : 14
    }

    /// Whether `picture`, as a reader found it, is this picture written as a front cover, its bytes aside:
    /// a front cover, or an MP4's, which says nothing of what it is; named by this MIME type, with no
    /// description, and of its size where the form states one.
    func isWritten(as picture: MediaPicture) -> Bool {
        (picture.type ?? MediaPicture.frontCover) == MediaPicture.frontCover && picture.mimeType == mimeType
            && picture.description == nil && (picture.width ?? width) == width
            && (picture.height ?? height) == height && picture.storedSize == UInt64(data.count)
            && !picture.isUnsynchronised
    }

    // MARK: - The headers

    private struct Head {
        let format: Format
        let width: Int
        let height: Int
        let depth: Int
        let colors: Int
    }

    /// A JPEG's size, from its first frame header (`SOF0` to `SOF15`, but `DHT`, `JPG` and `DAC`, which
    /// share those numbers): the sample precision, the height, the width, then the components.
    private static func jpeg(_ bytes: [UInt8]) -> Head? {
        guard bytes.starts(with: [0xFF, 0xD8]) else { return nil }
        var cursor = 2
        while cursor + 1 < bytes.count {
            guard bytes[cursor] == 0xFF else { return nil }
            let marker = bytes[cursor + 1]
            if marker == 0xFF {
                cursor += 1
                continue
            }
            cursor += 2
            if marker == 0x01 || (0xD0...0xD7).contains(marker) { continue }
            guard marker != 0xD9, marker != 0xDA, cursor + 2 <= bytes.count else { return nil }
            let length = Int(bytes[cursor]) << 8 | Int(bytes[cursor + 1])
            guard length >= 2, cursor + length <= bytes.count else { return nil }
            if (0xC0...0xCF).contains(marker), ![0xC4, 0xC8, 0xCC].contains(marker) {
                guard length >= 8 else { return nil }
                return Head(
                    format: .jpeg,
                    width: Int(bytes[cursor + 5]) << 8 | Int(bytes[cursor + 6]),
                    height: Int(bytes[cursor + 3]) << 8 | Int(bytes[cursor + 4]),
                    depth: Int(bytes[cursor + 2]) * Int(bytes[cursor + 7]),
                    colors: 0
                )
            }
            cursor += length
        }
        return nil
    }

    private static let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    /// A PNG's size, from its `IHDR`, which comes first: the width, the height, the bit depth and the colour
    /// type. A palette's colours are counted from its `PLTE`, which comes before the first `IDAT`.
    private static func png(_ bytes: [UInt8]) -> Head? {
        guard bytes.starts(with: pngSignature), bytes.count >= 33,
              Self.number(bytes, at: 8) == 13, bytes[12..<16].elementsEqual("IHDR".utf8)
        else { return nil }
        let bitDepth = Int(bytes[24])
        let samples: Int
        switch bytes[25] {
        case 0: samples = 1
        case 2: samples = 3
        case 4: samples = 2
        case 6: samples = 4
        case 3: return Head(
                format: .png,
                width: number(bytes, at: 16),
                height: number(bytes, at: 20),
                depth: 24,
                colors: paletteColors(bytes)
            )
        default: return nil
        }
        return Head(
            format: .png,
            width: number(bytes, at: 16),
            height: number(bytes, at: 20),
            depth: bitDepth * samples,
            colors: 0
        )
    }

    /// How many colours the `PLTE` chunk holds, three bytes each, or 0 where none comes before the pixels.
    private static func paletteColors(_ bytes: [UInt8]) -> Int {
        var cursor = 8
        while cursor + 12 <= bytes.count {
            let length = number(bytes, at: cursor)
            let type = bytes[cursor + 4..<cursor + 8]
            if type.elementsEqual("PLTE".utf8) { return length / 3 }
            if type.elementsEqual("IDAT".utf8) { return 0 }
            cursor += 12 + length
        }
        return 0
    }

    private static func number(_ bytes: [UInt8], at index: Int) -> Int {
        bytes[index..<index + 4].reduce(0) { $0 << 8 | Int($1) }
    }
}

/// What an edit does to a song's cover (PLAN.md §M46 ▸ Slice 10), `nil` where it leaves the pictures alone.
public enum SoundCoverEdit: Equatable, Sendable {
    /// The cover replaced with this picture, written as the front cover before every other picture.
    case set(SoundCover)
    /// The cover taken away.
    case remove
}

extension MediaTags {
    /// The picture Get Info shows as the cover, by its index in ``pictures``: the first front cover, else
    /// the first picture, which is what macOS shows of an MP3 or an M4A (probed 2026-12-18). An edit of the
    /// cover replaces or takes away this one.
    public var coverIndex: Int? {
        pictures.firstIndex { $0.type == MediaPicture.frontCover } ?? pictures.indices.first
    }
}
