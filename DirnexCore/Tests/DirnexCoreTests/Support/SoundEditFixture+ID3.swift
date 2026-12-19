import Foundation
import Testing

@testable import DirnexCore

/// MP3s minted for an edit of their tags, and their ID3 tags read back with nothing but the sizes the
/// format writes (PLAN.md §M46 ▸ Slice 6).
extension SoundEditFixture {
    /// An MP3: six frames of sound after `tag`, then `v1`.
    static func mp3(_ tag: [UInt8]?, v1: [UInt8]? = nil) -> Data {
        let frames = (0..<6).flatMap { SoundTestWriter.mpegFrame(fill: UInt8(0x50 + $0)) }
        return Data((tag ?? []) + frames + (v1 ?? []))
    }

    /// A tag's frames, each name with its body, read with nothing but the sizes the version writes.
    static func id3Frames(_ data: Data) -> [(id: String, body: Data)] {
        let bytes = [UInt8](data)
        guard bytes.starts(with: Array("ID3".utf8)) else { return [] }
        let version = bytes[3]
        let size = Int(bytes[6]) << 21 | Int(bytes[7]) << 14 | Int(bytes[8]) << 7 | Int(bytes[9])
        var frames: [(String, Data)] = []
        var cursor = 10
        while cursor + 10 <= 10 + size, bytes[cursor] != 0 {
            let head = bytes[cursor + 4..<cursor + 8]
            let length = version == 4
                ? head.reduce(0) { $0 << 7 | Int($1) }
                : head.reduce(0) { $0 << 8 | Int($1) }
            frames.append((
                String(bytes: bytes[cursor..<cursor + 4], encoding: .ascii) ?? "",
                Data(bytes[cursor + 10..<cursor + 10 + length])
            ))
            cursor += 10 + length
        }
        return frames
    }

    static func id3TagSize(_ data: Data) -> Int {
        let bytes = [UInt8](data.prefix(10))
        return 10 + (Int(bytes[6]) << 21 | Int(bytes[7]) << 14 | Int(bytes[8]) << 7 | Int(bytes[9]))
    }

    static func id3v1Tag(_ data: Data) throws -> ID3v1Tag {
        try #require(ID3v1Tag(Data(data.suffix(128))))
    }
}
