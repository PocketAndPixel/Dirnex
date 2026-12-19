import Foundation
import Testing

@testable import DirnexCore

/// The sound fixtures and minted songs an edit of their tags is planned for (PLAN.md §M46 ▸ Slice 6), and
/// the file a plan would leave, made in memory and read back by the core's own readers.
enum SoundEditFixture {
    static func bytes(_ name: String) throws -> Data {
        try Data(contentsOf: SoundDetailsTests.url(name))
    }

    static func song(_ data: Data) throws -> SoundMetadataSave.Song {
        try SoundMetadataSave.Song(source: DataByteSource(data))
    }

    static func tags(_ data: Data) throws -> MediaTags {
        try song(data).tags
    }

    /// What Get Info shows of the song in `data`, as an edit starts from it.
    static func metadata(_ data: Data) throws -> SoundMetadata {
        try SoundMetadata(tags(data))
    }

    /// The other tags of the song in `data`, as Get Info's table starts from them.
    static func otherTags(_ data: Data) throws -> SoundOtherTags {
        try #require(try song(data).otherTags(source: DataByteSource(data)))
    }

    /// The plan for giving the song in `data` the tags `edited`, the cover `cover` and the other tags
    /// `other`.
    static func plan(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        _ data: Data
    ) throws -> (plan: SoundTagPlan, chunkOffsets: [UInt64]?)? {
        try song(data).plan(edited, cover: cover, other: other, source: DataByteSource(data))
    }

    /// The file once `edit` is written into `data`: the bytes before its first stretch, then its tail.
    static func applied(_ edit: SoundFileEdit, to data: Data) -> Data {
        let start = Int(edit.tailStart)
        var result = Data(data.prefix(start))
        for piece in edit.tail {
            switch piece {
            case let .bytes(bytes): result += bytes
            case let .original(range): result += data[
                    start + range.lowerBound..<start + range.upperBound
                ]
            }
        }
        return result
    }

    /// The file `edited` and `cover` leave of `data`, checked as a save checks it: the new bytes where the
    /// plan put them, the moved ones unchanged, and the song reading as planned with its pictures as the
    /// plan names them, byte for byte.
    static func saved(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        _ data: Data
    ) throws -> (data: Data, plan: SoundTagPlan) {
        let planned = try #require(try plan(edited, cover: cover, other: other, data))
        let edit = planned.plan.edit
        let new = applied(edit, to: data)
        let source = DataByteSource(new)
        #expect(SoundFileWrite.holds(edit, source: source))
        let start = Int(edit.tailStart)
        #expect(SoundFileWrite.movedIntact(edit, old: Data(data[start...]), new: source))
        let original = try song(data)
        #expect(
            original.readsAsPlanned(planned.plan, chunkOffsets: planned.chunkOffsets, source: source)
        )
        let before = try original.tags.pictures.map { try $0.data(from: DataByteSource(data)) }
        let after = try song(new).tags.pictures.map { try $0.data(from: source) }
        #expect(
            after == SoundPictureSlot.bytes(planned.plan.pictures, old: before),
            "every picture byte for byte"
        )
        return (new, planned.plan)
    }

    // MARK: - FLAC

    /// A FLAC file's metadata blocks, each type without the last flag, and where the frames start.
    static func flacBlocks(_ data: Data, from start: Int = 0) -> (
        blocks: [(type: UInt8, body: Data)],
        audio: Int
    ) {
        var blocks: [(UInt8, Data)] = []
        var cursor = start + 4
        while cursor + 4 <= data.count {
            let header = data[cursor]
            let size = Int(data[cursor + 1]) << 16 | Int(data[cursor + 2]) << 8 | Int(
                data[cursor + 3]
            )
            blocks.append((header & 0x7F, Data(data[cursor + 4..<cursor + 4 + size])))
            cursor += 4 + size
            if header & 0x80 != 0 { break }
        }
        return (blocks, cursor)
    }

    /// The `NAME=value` entries of the comment block in `data`.
    static func comments(_ data: Data, from start: Int = 0) throws -> [String] {
        let body = try #require(flacBlocks(data, from: start).blocks.first { $0.type == 4 }?.body)
        let block = try #require(VorbisCommentBlock(body))
        return block.entries.map { String(bytes: $0, encoding: .utf8) ?? "<not UTF-8>" }
    }

    /// The fixture's FLAC with its blocks in `order` of their types, and the padding `padding` long.
    static func reorderedFLAC(_ order: [UInt8], padding: Int? = nil) throws -> Data {
        let data = try bytes("lavf-tagged.flac")
        let (blocks, audio) = flacBlocks(data)
        let reordered = try order.map { type -> (type: UInt8, body: [UInt8]) in
            let body = try #require(blocks.first { $0.type == type }?.body)
            return (
                type,
                type == 1 ? [UInt8](repeating: 0, count: padding ?? body.count) : [UInt8](body)
            )
        }
        return Data(SoundTestWriter.flac(reordered, audio: [UInt8](data[audio...])))
    }

    /// A minted FLAC file: `STREAMINFO`, a comment block holding `entries` where given, padding `padding`
    /// long where given, and a few bytes standing for its frames.
    static func mintedFLAC(
        _ entries: [String]?,
        vendor: String = "reference libFLAC 1.4.3",
        padding: Int?
    ) -> Data {
        var blocks: [(type: UInt8, body: [UInt8])] = [
            (0, SoundTestWriter.streamInfo(samples: 44100))
        ]
        if let entries { blocks.append((4, SoundTestWriter.vorbisComments(vendor: vendor, entries))) }
        if let padding { blocks.append((1, [UInt8](repeating: 0, count: padding))) }
        return Data(
            SoundTestWriter.flac(blocks, audio: [0xFF, 0xF8] + (0..<998).map { UInt8($0 % 251) })
        )
    }
}
