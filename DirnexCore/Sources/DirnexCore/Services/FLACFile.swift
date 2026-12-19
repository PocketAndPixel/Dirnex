import Foundation

public enum FLACError: Error, Equatable, Sendable {
    /// No `fLaC` where the stream should start.
    case notFLAC
    /// A metadata block that runs past the end of the file, or no `STREAMINFO` first.
    case damaged
}

/// A FLAC file's metadata, the blocks before its first frame (PLAN.md §M46 ▸ Slice 2): the stream's
/// shape from `STREAMINFO`, its tags from `VORBIS_COMMENT`, and where each `PICTURE` is.
///
/// **Reading walks the block headers and reads only what it shows**, skipping the pictures, which the
/// share's files carry in 763 of 1 157, up to 4 MB each (probed 2026-12-16). Every one of those files
/// put `STREAMINFO` first and its comments second or third, and none had an ID3 tag in front, which some
/// rippers write and which is stepped over here.
public struct FLACFile: Sendable {
    public var sampleRate: Int
    public var channels: Int
    public var bitsPerSample: Int
    /// Samples per channel in the whole stream, or `nil` where the encoder did not know.
    public var totalSamples: UInt64?
    /// Whether the encoder left the stream's checksum blank, as 85 of the share's files have.
    public var hasChecksum: Bool
    var comments: VorbisComments?
    public var pictures: [MediaPicture]
    /// Where the first frame starts, after every metadata block.
    public var audioStart: UInt64
    /// The file's length.
    public var length: UInt64

    /// The length in seconds, or `nil` where the sample count is unknown.
    public var duration: Double? {
        guard let totalSamples, sampleRate > 0 else { return nil }
        return Double(totalSamples) / Double(sampleRate)
    }

    /// The frames' bits a second, the metadata and its pictures left out, or `nil` with no length.
    public var audioBitRate: Int? {
        guard let duration, duration > 0, length > audioStart else { return nil }
        return Int((Double(length - audioStart) * 8 / duration).rounded())
    }

    /// The block types this reads.
    private enum Block: UInt8 {
        case streamInfo = 0
        case vorbisComment = 4
        case picture = 6
    }

    /// The most blocks read: a real file has a handful, and a damaged one could seem to have millions.
    private static let blockLimit = 1024
    /// The largest comment block read, far above any real one: the share's largest held lyrics.
    private static let commentLimit = 16 * 1024 * 1024

    public init(source: any RandomAccessByteSource) throws {
        length = source.length
        var offset = try ID3v2Tag.length(at: 0, in: source) ?? 0
        guard try source.read(at: offset, count: 4) == Data("fLaC".utf8) else { throw FLACError.notFLAC }
        offset += 4
        var info: Data?
        var comments: VorbisComments?
        var pictures: [MediaPicture] = []
        for _ in 0..<Self.blockLimit {
            let header = try source.read(at: offset, count: 4)
            guard header.count == 4 else { throw FLACError.damaged }
            let isLast = header[header.startIndex] & 0x80 != 0
            let type = Block(rawValue: header[header.startIndex] & 0x7F)
            let size = UInt64(header[header.startIndex + 1]) << 16 | UInt64(
                header[header.startIndex + 2]
            ) << 8
                | UInt64(header[header.startIndex + 3])
            let body = offset + 4..<offset + 4 + size
            guard body.upperBound <= length else { throw FLACError.damaged }
            switch type {
            case .streamInfo where info == nil:
                info = try source.read(at: body.lowerBound, count: Int(size))
            case .vorbisComment where comments == nil && size <= Self.commentLimit:
                comments = try VorbisComments(source.read(at: body.lowerBound, count: Int(size)))
            case .picture:
                if let picture = try Self.picture(in: body, source: source) { pictures.append(
                    picture
                ) }
            default:
                break
            }
            offset = body.upperBound
            if isLast { break }
        }
        guard let info, info.count >= 18 else { throw FLACError.damaged }
        let bytes = [UInt8](info)
        sampleRate = Int(bytes[10]) << 12 | Int(bytes[11]) << 4 | Int(bytes[12]) >> 4
        channels = Int(bytes[12] >> 1 & 7) + 1
        bitsPerSample = (Int(bytes[12] & 1) << 4 | Int(bytes[13]) >> 4) + 1
        let total = UInt64(bytes[13] & 0x0F) << 32 | UInt64(bytes[14]) << 24 | UInt64(bytes[15]) << 16
            | UInt64(bytes[16]) << 8 | UInt64(bytes[17])
        totalSamples = total > 0 ? total : nil
        hasChecksum = bytes.count >= 34 && bytes[18..<34].contains { $0 != 0 }
        self.comments = comments
        self.pictures = pictures
        audioStart = offset
    }

    /// The tags: the comments, and the pictures beside them.
    public var tags: MediaTags {
        var builder = MediaTagsBuilder()
        comments?.add(to: &builder)
        builder.pictures = pictures
        return builder.build()
    }

    /// The library that wrote the comments, "reference libFLAC 1.3.2 20170101".
    public var vendor: String? {
        comments?.vendor
    }

    /// A `PICTURE` block in `body`: its type, MIME type, description and size in pixels, then the
    /// picture's length and bytes, every number big-endian. Only the head is read.
    private static func picture(in body: Range<UInt64>, source: any RandomAccessByteSource) throws -> MediaPicture? {
        let head = try source.read(at: body.lowerBound, count: Int(min(body.count, 4096)))
        var cursor = 0
        func number() -> Int? {
            guard cursor + 4 <= head.count else { return nil }
            defer { cursor += 4 }
            return Int(MP4Bytes.uint32(head, at: cursor))
        }
        func string() -> String? {
            guard let count = number(), count <= head.count - cursor else { return nil }
            let start = head.startIndex + cursor
            cursor += count
            return String(bytes: head[start..<start + count], encoding: .utf8)
        }
        guard let type = number(), let mime = string(), let description = string(),
              let width = number(), let height = number(), number() != nil, number() != nil,
              let count = number()
        else { return nil }
        let start = body.lowerBound + UInt64(cursor)
        guard UInt64(count) <= body.upperBound - start else { return nil }
        var picture = MediaPicture(
            type: type,
            mimeType: mime.isEmpty ? nil : mime,
            location: start..<start + UInt64(count)
        )
        picture.description = description.isEmpty ? nil : description
        picture.width = width > 0 ? width : nil
        picture.height = height > 0 ? height : nil
        return picture
    }
}
