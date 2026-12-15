import Foundation

/// A Vorbis comment block, the tags of a FLAC file (and of Ogg Vorbis and Opus): the encoder's name,
/// then `NAME=value` pairs, every length little-endian (PLAN.md §M46 ▸ Slice 2).
///
/// Names are case-blind by the specification, and the share's FLAC files write them both ways: 29
/// spellings other than upper case, all from FFmpeg or iTunes (`title`, `Album Artist`, probed
/// 2026-12-16). Every value there was UTF-8, as the format requires, so a value that is not is read as
/// Latin-1 rather than dropped.
struct VorbisComments: Equatable, Sendable {
    /// The library that wrote the block: "reference libFLAC 1.3.2 20170101", "Lavf57.34.103".
    var vendor: String?
    /// Every pair in the file's order, the name as written.
    var entries: [(name: String, value: String)]

    static func == (lhs: VorbisComments, rhs: VorbisComments) -> Bool {
        lhs.vendor == rhs.vendor && lhs.entries.elementsEqual(rhs.entries) { $0 == $1 }
    }

    /// The block in `data`, or `nil` where a length runs past its end. An entry with no `=` is skipped.
    init?(_ data: Data) {
        var cursor = 0
        func field() -> Data? {
            guard cursor + 4 <= data.count else { return nil }
            let length = Int(RIFFBytes.uint32(data, at: cursor))
            cursor += 4
            guard length <= data.count - cursor else { return nil }
            let start = data.startIndex + cursor
            cursor += length
            return data[start..<start + length]
        }
        guard let vendorBytes = field(), cursor + 4 <= data.count else { return nil }
        let vendorText = Self.text(vendorBytes)
        vendor = vendorText.isEmpty ? nil : vendorText
        let count = Int(RIFFBytes.uint32(data, at: cursor))
        cursor += 4
        var entries: [(name: String, value: String)] = []
        for _ in 0..<min(count, data.count / 4) {
            guard let bytes = field() else { return nil }
            let text = Self.text(bytes)
            guard let equals = text.firstIndex(of: "=") else { continue }
            entries.append((String(text[..<equals]), String(text[text.index(after: equals)...])))
        }
        self.entries = entries
    }

    private static func text(_ bytes: Data) -> String {
        String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    // MARK: - Tags

    /// The names that fill `MediaTags`' fields, upper-cased, each with its rank among those of its
    /// field: `DATE` before `YEAR`, `COMMENT` before `DESCRIPTION`. The spellings are those of the
    /// share's files and of the taggers that write them (foobar2000, Mp3tag, EAC, FFmpeg).
    private static let fields: [String: (MediaTagsBuilder.Field, Int)] = [
        "TITLE": (.title, 0),
        "ARTIST": (.artist, 0),
        "ALBUM": (.album, 0),
        "ALBUMARTIST": (.albumArtist, 0), "ALBUM ARTIST": (.albumArtist, 1),
        "ALBUM_ARTIST": (.albumArtist, 2),
        "TRACKNUMBER": (.track, 0),
        "TRACKTOTAL": (.trackCount, 0), "TOTALTRACKS": (.trackCount, 1),
        "DISCNUMBER": (.disc, 0),
        "DISCTOTAL": (.discCount, 0), "TOTALDISCS": (.discCount, 1),
        "DATE": (.date, 0), "YEAR": (.date, 1),
        "GENRE": (.genre, 0),
        "COMPOSER": (.composer, 0),
        "COMMENT": (.comment, 0), "DESCRIPTION": (.comment, 1),
        "COPYRIGHT": (.copyright, 0),
        "ORGANIZATION": (.publisher, 0), "LABEL": (.publisher, 1), "PUBLISHER": (.publisher, 2)
    ]

    /// Names whose values are a picture or a file in base64, which no list can show: Ogg's covers.
    private static let encodedPictures: Set<String> = [
        "METADATA_BLOCK_PICTURE",
        "COVERART",
        "COVERARTMIME"
    ]

    /// The pairs added to `builder` in order.
    func add(to builder: inout MediaTagsBuilder) {
        for (name, value) in entries {
            let key = name.uppercased()
            guard !Self.encodedPictures.contains(key) else { continue }
            let field = Self.fields[key]
            builder.add(value, name: name, field: field?.0, rank: field?.1 ?? 0)
        }
    }
}
