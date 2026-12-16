import Foundation
import Testing

@testable import DirnexCore

/// An M4A's boxes walked here, with nothing of the writer's (PLAN.md §M46 ▸ Slice 6), and minted into the
/// shapes the fixtures lack.
extension SoundEditFixture {
    struct MP4Box {
        let type: String
        let start: Int
        let end: Int
    }

    /// The boxes of an MP4 in `data[range]`, each type read as Latin-1, so `©nam` is itself.
    static func boxes(_ data: Data, _ range: Range<Int>) -> [MP4Box] {
        var boxes: [MP4Box] = []
        var cursor = range.lowerBound
        while cursor + 8 <= range.upperBound {
            let size = data[cursor..<cursor + 4].reduce(0) { $0 << 8 | Int($1) }
            guard size >= 8, cursor + size <= range.upperBound else { break }
            let type = String(bytes: data[cursor + 4..<cursor + 8], encoding: .isoLatin1) ?? ""
            boxes.append(MP4Box(type: type, start: cursor, end: cursor + size))
            cursor += size
        }
        return boxes
    }

    /// The box at `path` from the top, `meta` read as ISO's full box.
    static func box(_ path: [String], in data: Data) throws -> MP4Box {
        var range = 0..<data.count
        var found: MP4Box?
        for type in path {
            let box: MP4Box = try #require(boxes(data, range).first { $0.type == type }, "\(path)")
            found = box
            range = box.start + (type == "meta" ? 12 : 8)..<box.end
        }
        return try #require(found)
    }

    static func chunkOffsets(_ data: Data) throws -> [Int] {
        let table = try box(["moov", "trak", "mdia", "minf", "stbl", "stco"], in: data)
        let count = data[table.start + 12..<table.start + 16].reduce(0) { $0 << 8 | Int($1) }
        return (0..<count).map { index in
            let at = table.start + 16 + 4 * index
            return data[at..<at + 4].reduce(0) { $0 << 8 | Int($1) }
        }
    }

    static func items(_ data: Data) throws -> [String] {
        let list = try box(["moov", "udta", "meta", "ilst"], in: data)
        return boxes(data, list.start + 8..<list.end).map(\.type)
    }

    /// `data` with `new` put in at `offset`, each box starting at `growing` that much longer.
    static func inserting(_ new: [UInt8], into data: Data, at offset: Int, growing: [MP4Box]) -> Data {
        var bytes = [UInt8](data)
        for box in growing {
            let size = box.end - box.start + new.count
            bytes.replaceSubrange(box.start..<box.start + 4, with: MP4TestWriter.be32(size))
        }
        bytes.insert(contentsOf: new, at: offset)
        return Data(bytes)
    }

    /// The sound's bytes: what `mdat` holds.
    static func sound(_ data: Data) throws -> Data {
        let mdat = try box(["mdat"], in: data)
        return data[mdat.start + 8..<mdat.end]
    }

    static func retitled(_ data: Data, _ title: String) throws -> SoundMetadata {
        var edited = try metadata(data)
        edited.title = title
        return edited
    }
}
