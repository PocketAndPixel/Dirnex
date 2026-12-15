import Foundation

/// What an ID3v2 tag's frames say, as `MediaTags` (PLAN.md §M46 ▸ Slice 2).
///
/// **A frame with no field of its own is listed under the name Mp3tag gives it** (`TBPM` as `BPM`,
/// `TSRC` as `ISRC`), the names a FLAC file's comments use for the same things, so a tag reads alike in
/// both. A frame outside that list is listed as itself, and a user-defined `TXXX` or `WXXX` by its
/// description, an undescribed `WXXX` as Mp3tag's WWW.
/// Binary frames (`PRIV`, 102 of them on the share, `GEOB`, `UFID`) say nothing to a person and are
/// left out.
extension ID3v2Tag {
    /// The frames that fill `MediaTags`' fields, with their rank among those of a field.
    private static let fields: [String: (MediaTagsBuilder.Field, Int)] = [
        "TIT2": (.title, 0), "TPE1": (.artist, 0), "TALB": (.album, 0), "TPE2": (.albumArtist, 0),
        "TRCK": (.track, 0), "TPOS": (.disc, 0), "TDRC": (.date, 0), "TYER": (.date, 1),
        "TCON": (.genre, 0), "TCOM": (.composer, 0), "TCOP": (.copyright, 0),
        "TPUB": (.publisher, 0)
    ]

    /// Mp3tag's names for the other frames people write.
    private static let names: [String: String] = [
        "TIT1": "CONTENTGROUP", "TIT3": "SUBTITLE", "TPE3": "CONDUCTOR", "TPE4": "MIXARTIST",
        "TEXT": "LYRICIST", "TOLY": "ORIGLYRICIST", "TOPE": "ORIGARTIST", "TOAL": "ORIGALBUM",
        "TOFN": "ORIGFILENAME", "TORY": "ORIGYEAR", "TDOR": "ORIGYEAR", "TBPM": "BPM",
        "TKEY": "INITIALKEY",
        "TLAN": "LANGUAGE", "TLEN": "LENGTH", "TMED": "MEDIATYPE", "TSRC": "ISRC",
        "TENC": "ENCODEDBY",
        "TCMP": "COMPILATION", "TSOA": "ALBUMSORT", "TSOP": "ARTISTSORT", "TSOT": "TITLESORT",
        "TSO2": "ALBUMARTISTSORT", "TSOC": "COMPOSERSORT", "TDEN": "ENCODINGTIME",
        "TDRL": "RELEASETIME",
        "TDTG": "TAGGINGTIME", "TMOO": "MOOD", "TPRO": "PRODUCEDNOTICE", "TOWN": "FILEOWNER",
        "TRSN": "NETRADIOSTATION", "TRSO": "NETRADIOOWNER", "TFLT": "FILETYPE",
        "TIPL": "INVOLVEDPEOPLE",
        "TMCL": "MUSICIANCREDITS", "TSST": "SETSUBTITLE", "USLT": "UNSYNCEDLYRICS",
        "WOAR": "WWWARTIST", "WCOM": "WWWCOMMERCIALINFO", "WCOP": "WWWCOPYRIGHT",
        "WOAF": "WWWAUDIOFILE",
        "WOAS": "WWWAUDIOSOURCE", "WORS": "WWWRADIOPAGE", "WPAY": "WWWPAYMENT",
        "WPUB": "WWWPUBLISHER", "WXXX": "WWW"
    ]

    /// Frames read elsewhere: `TSSE` is the encoder (`encoderSettings`), and `TDAT` and `TIME` complete
    /// `TYER`'s date.
    private static let readElsewhere: Set<String> = ["TSSE", "TDAT", "TIME"]

    /// 2.2's names for the frames 2.3 renamed.
    static let version2Names: [String: String] = [
        "TT1": "TIT1", "TT2": "TIT2", "TT3": "TIT3", "TP1": "TPE1", "TP2": "TPE2", "TP3": "TPE3",
        "TP4": "TPE4", "TCM": "TCOM", "TXT": "TEXT", "TLA": "TLAN", "TCO": "TCON", "TAL": "TALB",
        "TPA": "TPOS", "TRK": "TRCK", "TRC": "TSRC", "TYE": "TYER", "TDA": "TDAT", "TIM": "TIME",
        "TMT": "TMED", "TFT": "TFLT", "TBP": "TBPM", "TCR": "TCOP", "TPB": "TPUB", "TEN": "TENC",
        "TSS": "TSSE", "TOF": "TOFN", "TLE": "TLEN", "TKE": "TKEY", "TOT": "TOAL", "TOA": "TOPE",
        "TOL": "TOLY", "TOR": "TORY", "TXX": "TXXX", "WAF": "WOAF", "WAR": "WOAR", "WAS": "WOAS",
        "WCM": "WCOM", "WCP": "WCOP", "WPB": "WPUB", "WXX": "WXXX", "COM": "COMM", "PIC": "APIC",
        "ULT": "USLT", "TCP": "TCMP", "TS2": "TSO2", "TSA": "TSOA", "TSC": "TSOC", "TSP": "TSOP",
        "TST": "TSOT"
    ]

    /// The largest frame read for its text, above any lyrics: a bigger one is a picture misnamed.
    private static let textLimit = 1024 * 1024
    /// What is read of a picture frame to find where the picture starts.
    private static let pictureHeadLimit = 8192

    /// The frames added to `builder` in order, the pictures among them.
    func add(to builder: inout MediaTagsBuilder) throws {
        for frame in frames where !Self.readElsewhere.contains(frame.id) {
            if frame.id == "APIC" {
                if let picture = try picture(frame) { builder.pictures.append(picture) }
                continue
            }
            guard frame.body.count <= Self.textLimit,
                  frame.id.first == "T" || frame.id.first == "W" || ["COMM", "USLT"].contains(
                      frame.id
                  )
            else { continue }
            try add(frame, to: &builder)
        }
    }

    private func add(_ frame: Frame, to builder: inout MediaTagsBuilder) throws {
        let content = try content(of: frame)
        switch frame.id {
        case "TXXX", "WXXX":
            guard let encoding = content.first else { return }
            let (description, rest) = Self.string(content.dropFirst(), encoding: encoding)
            let values = frame.id == "WXXX"
                ? [Self.latin1(rest)]
                : Self.strings(rest, encoding: encoding)
            for value in values {
                // A link with no description is Mp3tag's WWW; a text with none keeps the frame's name.
                let name = description.isEmpty ? Self.names[frame.id] ?? frame.id : description
                builder.add(value, name: name, field: nil)
            }
        case "COMM", "USLT":
            guard content.count > 4, let encoding = content.first else { return }
            let (description, rest) = Self.string(content.dropFirst(4), encoding: encoding)
            let text = Self.joined(Self.strings(rest, encoding: encoding))
            if frame.id == "USLT" {
                builder.add(text, name: Self.names["USLT"] ?? "USLT", field: nil)
            } else if description.hasPrefix("iTun") {
                // iTunes' own figures, `iTunNORM` and the like, which are hexadecimal.
                builder.add(text, name: description, field: nil)
            } else {
                builder.add(
                    text,
                    name: description.isEmpty ? "COMMENT" : description,
                    field: .comment,
                    rank: description.isEmpty ? 0 : 1
                )
            }
        case "TCON":
            for genre in textValues(content).flatMap(Self.genres) {
                builder.add(genre, name: "GENRE", field: .genre)
            }
        case "TYER":
            builder.add(
                try dated(Self.joined(textValues(content))),
                name: "YEAR",
                field: .date,
                rank: 1
            )
        default:
            if frame.id.first == "W" {
                builder.add(Self.latin1(content), name: Self.names[frame.id] ?? frame.id, field: nil)
                return
            }
            // Each value apart, so the builder joins them and drops a repeat.
            let field = Self.fields[frame.id]
            for value in textValues(content) {
                builder.add(
                    value,
                    name: Self.names[frame.id] ?? frame.id,
                    field: field?.0,
                    rank: field?.1 ?? 0
                )
            }
        }
    }

    /// `TSSE`, the encoder and its settings as the encoder wrote them ("LAME 64bits version 3.100").
    func encoderSettings() throws -> String? {
        guard let frame = frames.first(where: { $0.id == "TSSE" }) else { return nil }
        let text = Self.joined(textValues(try content(of: frame)))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        return text.isEmpty ? nil : text
    }

    /// 2.3's year with the day and month `TDAT` gives it, "DDMM", as 2.4's `TDRC` would write it.
    private func dated(_ year: String) throws -> String {
        guard year.count == 4, let frame = frames.first(where: { $0.id == "TDAT" }),
              let day = textValues(try content(of: frame)).first, day.count == 4, day.allSatisfy(
                  \.isASCII
              ),
              day.allSatisfy(\.isNumber)
        else { return year }
        return "\(year)-\(day.suffix(2))-\(day.prefix(2))"
    }

    // MARK: - Pictures

    /// An `APIC` frame's picture: its encoding, MIME type, type and description, then the bytes. A 2.2
    /// `PIC` names an image format in three letters where the MIME type would be.
    private func picture(_ frame: Frame) throws -> MediaPicture? {
        let head = try content(of: frame, limit: Self.pictureHeadLimit)
        guard let encoding = head.first else { return nil }
        let mime: String
        var cursor: Data.SubSequence
        if version == 2 {
            guard head.count >= 5 else { return nil }
            let format = Self.latin1(head.dropFirst().prefix(3)).uppercased()
            mime = format == "JPG" ? "image/jpeg" : format == "PNG" ? "image/png" : format
            cursor = head.dropFirst(4)
        } else {
            let (text, rest) = Self.string(head.dropFirst(), encoding: 0)
            mime = text
            cursor = rest
        }
        guard let type = cursor.first else { return nil }
        let (description, data) = Self.string(cursor.dropFirst(), encoding: encoding)
        cursor = data
        let offset = cursor.startIndex - head.startIndex
        let (location, unsynchronised) = try fileLocation(of: frame, from: offset)
        guard !location.isEmpty else { return nil }
        var picture = MediaPicture(
            type: Int(type),
            mimeType: mime.isEmpty ? nil : mime.lowercased(),
            location: location
        )
        picture.description = description.isEmpty ? nil : description
        picture.isUnsynchronised = unsynchronised
        return picture
    }

    // MARK: - Text

    /// A text frame's values: its encoding, then the values, which 2.4 separates with the terminator.
    private func textValues(_ content: Data) -> [String] {
        guard let encoding = content.first else { return [] }
        return Self.strings(content.dropFirst(), encoding: encoding)
    }

    /// The values in `bytes`, split at the encoding's terminator, the empty ones left out.
    static func strings(_ bytes: Data.SubSequence, encoding: UInt8) -> [String] {
        var values: [String] = []
        var rest = bytes
        while !rest.isEmpty {
            let (value, after) = string(rest, encoding: encoding)
            if !value.isEmpty { values.append(value) }
            guard after.count < rest.count else { break }
            rest = after
        }
        return values
    }

    /// The text at the start of `bytes` to its terminator, and the bytes after the terminator. Latin-1
    /// and UTF-8 end in one zero, UTF-16 in two on an even offset.
    static func string(_ bytes: Data.SubSequence, encoding: UInt8) -> (String, Data.SubSequence) {
        let isWide = encoding == 1 || encoding == 2
        var end = bytes.startIndex
        while end < bytes.endIndex {
            if isWide {
                if end + 1 < bytes.endIndex, bytes[end] == 0, bytes[end + 1] == 0 { break }
                end += 2
            } else {
                if bytes[end] == 0 { break }
                end += 1
            }
        }
        end = min(end, bytes.endIndex)
        let after = min(bytes.endIndex, end + (isWide ? 2 : 1))
        return (decode(bytes[bytes.startIndex..<end], encoding: encoding), bytes[after...])
    }

    /// `bytes` in ID3's encoding `encoding`: 0 Latin-1, 1 UTF-16 after its byte-order mark, 2 UTF-16
    /// big-endian, 3 UTF-8. UTF-16 with no mark is read little-endian, as Windows writes it.
    private static func decode(_ bytes: Data.SubSequence, encoding: UInt8) -> String {
        switch encoding {
        case 1:
            if bytes.starts(with: [0xFE, 0xFF]) {
                return String(bytes: bytes.dropFirst(2), encoding: .utf16BigEndian) ?? ""
            }
            let body = bytes.starts(with: [0xFF, 0xFE]) ? bytes.dropFirst(2) : bytes
            return String(bytes: body, encoding: .utf16LittleEndian) ?? ""
        case 2:
            return String(bytes: bytes, encoding: .utf16BigEndian) ?? ""
        case 3:
            return String(bytes: bytes, encoding: .utf8) ?? latin1(bytes)
        default:
            return latin1(bytes)
        }
    }

    static func latin1(_ bytes: Data.SubSequence) -> String {
        String(bytes: bytes.prefix { $0 != 0 }, encoding: .isoLatin1) ?? ""
    }

    private static func joined(_ values: [String]) -> String {
        values.joined(separator: MediaTags.valueSeparator)
    }

    // MARK: - Genres

    /// A genre value as ID3 writes it: names, numbers into ID3v1's table in 2.4 ("13"), references in
    /// parentheses in 2.3 ("(13)", "(17)(13)", "(13)Pop"), where text after them refines the last, and
    /// `RX` and `CR` for a remix and a cover. "((" opens text that starts with a parenthesis.
    static func genres(_ value: String) -> [String] {
        if let number = MediaTagsBuilder.integer(value) {
            return [ID3Genre.name(number) ?? value]
        }
        if let special = specialGenres[value] { return [special] }
        var names: [String] = []
        var rest = Substring(value)
        while rest.hasPrefix("("), !rest.hasPrefix("(("), let close = rest.firstIndex(of: ")") {
            let reference = String(rest[rest.index(after: rest.startIndex)..<close])
            guard let name = MediaTagsBuilder.integer(reference).flatMap(ID3Genre.name)
                ?? specialGenres[reference]
            else { break }
            names.append(name)
            rest = rest[rest.index(after: close)...]
        }
        let text = rest.hasPrefix("((") ? String(rest.dropFirst()) : String(rest)
        guard !text.isEmpty else { return names }
        if names.isEmpty { return [text] }
        names[names.count - 1] = text
        return names
    }

    private static let specialGenres = ["RX": "Remix", "CR": "Cover"]
}
