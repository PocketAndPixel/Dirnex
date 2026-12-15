import Foundation

@testable import DirnexCore

/// Bytes of the sound formats Get Info reads (PLAN.md §M46 ▸ Slice 2), minted for what the fixtures'
/// encoders never write: ID3v2.2, unsynchronisation, iTunes' plain 2.4 sizes, a `VBRI` header.
enum SoundTestWriter {
    // MARK: - ID3v2

    /// Four bytes of seven bits.
    static func synchsafe(_ value: Int) -> [UInt8] {
        [
            UInt8(value >> 21 & 0x7F),
            UInt8(value >> 14 & 0x7F),
            UInt8(value >> 7 & 0x7F),
            UInt8(value & 0x7F)
        ]
    }

    /// A whole tag: its header and `body`, the frames and any padding.
    static func tag(version: UInt8, flags: UInt8 = 0, _ body: [UInt8]) -> [UInt8] {
        Array("ID3".utf8) + [version, 0, flags] + synchsafe(body.count) + body
    }

    /// A 2.3 or 2.4 frame: its name, its size as the version writes it (or plainly, as iTunes wrote
    /// 2.4), its flags and its body.
    static func frame(
        _ id: String,
        _ body: [UInt8],
        version: Int = 3,
        flags: [UInt8] = [0, 0],
        plainSize: Bool = false
    ) -> [UInt8] {
        let size = version == 4 && !plainSize ? synchsafe(body.count) : MP4TestWriter.be32(
            body.count
        )
        return Array(id.utf8) + size + flags + body
    }

    /// A 2.2 frame: three characters and three bytes of size.
    static func frame22(_ id: String, _ body: [UInt8]) -> [UInt8] {
        Array(id.utf8) + [
            UInt8(body.count >> 16 & 0xFF),
            UInt8(body.count >> 8 & 0xFF),
            UInt8(body.count & 0xFF)
        ]
            + body
    }

    /// A text frame's body in Latin-1, encoding 0.
    static func latin1(_ text: String) -> [UInt8] {
        [0] + (text.data(using: .isoLatin1).map { [UInt8]($0) } ?? [])
    }

    /// A text frame's body in UTF-16 after a little-endian mark, encoding 1.
    static func utf16(_ text: String) -> [UInt8] {
        [1, 0xFF, 0xFE] + (text.data(using: .utf16LittleEndian).map { [UInt8]($0) } ?? [])
    }

    /// A text frame's body in UTF-8, encoding 3, its values separated by the terminator.
    static func utf8(_ values: String...) -> [UInt8] {
        [3] + values.map { Array($0.utf8) }.joined(separator: [0])
    }

    /// The zero ID3 puts after every `FF`: after every one here, which a reader takes out just the same.
    static func unsynchronised(_ bytes: [UInt8]) -> [UInt8] {
        bytes.flatMap { $0 == 0xFF ? [0xFF, 0] : [$0] }
    }

    // MARK: - MPEG audio

    /// An MPEG-1 layer III frame at 44.1 kHz: `rate` is the header's rate index (9 is 128 kbit/s, 417
    /// bytes; 5 is 64, 208 bytes), filled with `fill`.
    static func mpegFrame(rate: UInt8 = 9, mono: Bool = false, fill: UInt8 = 0x55) -> [UInt8] {
        let rates = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]
        let length = 144 * rates[Int(rate)] * 1000 / 44100
        return [0xFF, 0xFB, rate << 4, mono ? 0xC0 : 0x00] + [UInt8](
            repeating: fill,
            count: length - 4
        )
    }

    /// `frame` with `header`'s bytes written over it from `offset`.
    static func writing(_ header: [UInt8], into frame: [UInt8], at offset: Int) -> [UInt8] {
        var frame = frame
        frame.replaceSubrange(offset..<offset + header.count, with: header)
        return frame
    }

    /// A `Xing` or `Info` header with every field, then LAME's: its name, the method, and the delay and
    /// padding 21 bytes after the name.
    static func xing(
        _ tag: String = "Xing",
        frames: Int,
        bytes: Int,
        encoder: String? = "LAME3.100",
        method: UInt8 = 3,
        delay: Int = 576,
        padding: Int = 1000
    ) -> [UInt8] {
        var header = Array(tag.utf8) + MP4TestWriter.be32(0x0F) + MP4TestWriter.be32(frames)
            + MP4TestWriter.be32(bytes) + [UInt8](repeating: 0, count: 100) + MP4TestWriter.be32(50)
        guard let encoder else { return header }
        let gap = delay << 12 | padding
        header += Array(encoder.utf8.prefix(9)) + [UInt8](
            repeating: 0,
            count: max(0, 9 - encoder.utf8.count)
        )
        header += [method] + [UInt8](repeating: 0, count: 11)
        header += [UInt8(gap >> 16 & 0xFF), UInt8(gap >> 8 & 0xFF), UInt8(gap & 0xFF)]
        return header
    }

    /// An ID3v1.1 tag: a title, an album, the track in the comment's last byte, and a genre number.
    static func id3v1(title: String, album: String = "", track: UInt8 = 0, genre: UInt8 = 255) -> [
        UInt8
    ] {
        func field(_ text: String, _ length: Int) -> [UInt8] {
            let bytes = Array((text.data(using: .isoLatin1) ?? Data()).prefix(length))
            return bytes + [UInt8](repeating: 0, count: length - bytes.count)
        }
        return Array("TAG".utf8) + field(title, 30) + field("", 30) + field(album, 30) + field(
            "1999",
            4
        )
            + field("", 28) + [0, track, genre]
    }

    /// An APEv2 tag with a header and one item, as it sits before an ID3v1 tag: 79 bytes.
    static func apeTag() -> [UInt8] {
        let item = le32(1) + le32(0) + Array("Title".utf8) + [0] + Array("x".utf8)
        func block(isHeader: Bool) -> [UInt8] {
            let flags = 0x8000_0000 | (isHeader ? 0x2000_0000 : 0)
            return Array("APETAGEX".utf8) + le32(2000) + le32(item.count + 32) + le32(1) + le32(
                flags
            )
                + [UInt8](repeating: 0, count: 8)
        }
        return block(isHeader: true) + item + block(isHeader: false)
    }

    static func le32(_ value: Int) -> [UInt8] {
        (0..<4).map { UInt8(value >> (8 * $0) & 0xFF) }
    }

    // MARK: - FLAC

    /// A FLAC file's metadata, each block's type and body, the last marked, then `audio`.
    static func flac(_ blocks: [(type: UInt8, body: [UInt8])], audio: [UInt8] = [0xFF, 0xF8, 0, 0]) -> [
        UInt8
    ] {
        var bytes = Array("fLaC".utf8)
        for (index, block) in blocks.enumerated() {
            let type = block.type | (index == blocks.count - 1 ? 0x80 : 0)
            let size = block.body.count
            bytes += [type, UInt8(size >> 16 & 0xFF), UInt8(size >> 8 & 0xFF), UInt8(size & 0xFF)] + block.body
        }
        return bytes + audio
    }

    /// `STREAMINFO` for `rate`, `channels` and `bits`, `samples` long, its checksum all zero.
    static func streamInfo(rate: Int = 44100, channels: Int = 2, bits: Int = 16, samples: Int) -> [
        UInt8
    ] {
        let packed = UInt64(rate) << 44 | UInt64(channels - 1) << 41 | UInt64(bits - 1) << 36 | UInt64(
            samples
        )
        return [0, 16, 0, 16, 0, 0, 0, 0, 0, 0] + (0..<8).map { UInt8(packed >> (56 - 8 * $0) & 0xFF) }
            + [UInt8](repeating: 0, count: 16)
    }

    /// A Vorbis comment block naming `vendor`, with `pairs` written as `NAME=value`.
    static func vorbisComments(vendor: String = "test", _ pairs: [String]) -> [UInt8] {
        var bytes = le32(vendor.utf8.count) + Array(vendor.utf8) + le32(pairs.count)
        for pair in pairs {
            bytes += le32(pair.utf8.count) + Array(pair.utf8)
        }
        return bytes
    }
}
