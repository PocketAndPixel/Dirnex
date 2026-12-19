import Foundation

/// The 128 bytes of an ID3v1 tag at the end of an MP3 (PLAN.md §M46 ▸ Slice 2): title, artist and
/// album in 30 bytes each, a year in four, a comment in 30, or 28 and a track number in ID3v1.1, and a
/// genre's number.
///
/// **Read only for what an ID3v2 tag leaves out**, which on the share is everything in 18 files with no
/// other tag (probed 2026-12-16). The text is Latin-1, as the format says. Two files there hold Russian
/// in Windows-1251 instead and would read as accented Latin, but both carry the same words correctly in
/// their ID3v2 tag, and no reader can tell one code page from another (PLAN.md §M27).
struct ID3v1Tag: Equatable, Sendable {
    var title: String?
    var artist: String?
    var album: String?
    var year: String?
    var comment: String?
    var track: Int?
    var genre: String?

    static let length: UInt64 = 128

    /// The tag in the last 128 bytes of `source`, or `nil` where they are not one.
    init?(source: any RandomAccessByteSource) throws {
        guard source.length >= Self.length else { return nil }
        let bytes = try source.read(at: source.length - Self.length, count: Int(Self.length))
        self.init(bytes)
    }

    init?(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count == Int(Self.length), bytes.starts(with: Array("TAG".utf8)) else { return nil }
        func text(_ range: Range<Int>) -> String? {
            let field = bytes[range].prefix { $0 != 0 }
            let value = (String(bytes: field, encoding: .isoLatin1) ?? "").trimmingCharacters(
                in: .whitespaces
            )
            return value.isEmpty ? nil : value
        }
        title = text(3..<33)
        artist = text(33..<63)
        album = text(63..<93)
        year = text(93..<97)
        // ID3v1.1: a zero at the comment's 29th byte, and the track in its 30th.
        if bytes[125] == 0, bytes[126] != 0 {
            comment = text(97..<125)
            track = Int(bytes[126])
        } else {
            comment = text(97..<127)
        }
        genre = ID3Genre.name(Int(bytes[127]))
    }

    /// Its fields added to `builder`, each ranked after every ID3v2 frame, so it fills only what that
    /// tag left empty.
    func add(to builder: inout MediaTagsBuilder) {
        let rank = 10
        let fields: [(String?, MediaTagsBuilder.Field)] = [
            (title, .title), (artist, .artist), (album, .album), (year, .date), (comment, .comment),
            (track.map(String.init), .track), (genre, .genre)
        ]
        for (value, field) in fields {
            if let value { builder.add(
                value,
                name: "ID3v1",
                field: field,
                rank: rank,
                isListedUnused: false
            ) }
        }
    }
}
