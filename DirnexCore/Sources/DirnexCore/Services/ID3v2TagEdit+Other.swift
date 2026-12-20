import Foundation

/// An MP3's other tags written into its ID3v2 tag (PLAN.md §M46 ▸ Slice 14).
///
/// **A changed frame stays the frame it was**: a comment keeps its language and its description, a link
/// stays a link, and a frame of several values keeps the ones the edit left. **A new one goes in the frame
/// its name has** (`BPM` in `TBPM`), as long as the tag's version has that frame, and otherwise in a
/// `TXXX` described by the name, which lists the same.
///
/// A link frame holds Latin-1 and nothing else, so an address with other letters goes in a `TXXX` too
/// rather than being changed.
extension ID3v2TagEdit {
    /// The frames of the tag in `source` as the reader sorts them, none where it has no tag.
    static func tagEntries(in source: any RandomAccessByteSource) throws -> [SoundTagEntry] {
        guard let stored = try ID3v2TagEdit(source: source) else { return [] }
        guard let tag = try ID3v2Tag(source: source) else { throw SoundEditRefusal.unusualTag }
        return try stored.tagEntries(tag)
    }

    /// The frames that take the place of one named `id`, whose content was `content`, once `change` is made:
    /// none where it lost every value.
    static func frames(
        rewriting id: String,
        content: Data,
        change: SoundOtherTagsPlan.Change,
        version: Int
    ) -> Data {
        let values = change.values.compactMap(\.self)
        var data = values.isEmpty ? Data() : frame(
            id,
            values: values,
            content: content,
            version: version
        )
        for tag in change.renamed { data += frame(for: tag, version: version, isLink: id == "WXXX") }
        return data
    }

    /// A frame named `id` again, holding `values`, with what `content` says beside its values.
    private static func frame(_ id: String, values: [String], content: Data, version: Int) -> Data {
        let encoding = content.first ?? 0
        switch id {
        case "TXXX":
            let description = ID3v2Tag.string(content.dropFirst(), encoding: encoding).0
            return described("TXXX", description, values, version: version)
        case "WXXX":
            let description = ID3v2Tag.string(content.dropFirst(), encoding: encoding).0
            return link(values[0], description: description, version: version)
        case "COMM", "USLT":
            let language = Data(content.dropFirst().prefix(3))
            let description = ID3v2Tag.string(content.dropFirst(4), encoding: encoding).0
            return described(id, description, values, language: language, version: version)
        case "TYER":
            return yearFrames(values[0], version: version)
        default:
            if id.first == "W" {
                guard let address = latin1(values[0]) else {
                    return described("TXXX", ID3v2Tag.names[id] ?? id, values, version: version)
                }
                return frame(id, body: address, version: version)
            }
            return text(id, values, version: version)
        }
    }

    /// A frame for a tag added under a name, or renamed to it: the frame the name has in this version, or a
    /// `TXXX`. `isLink` keeps a renamed `WXXX` a link.
    static func frame(for tag: MediaTagEntry, version: Int, isLink: Bool = false) -> Data {
        guard let id = place(tag.name, version: version) else {
            return isLink
                ? link(tag.value, description: tag.name, version: version)
                : described("TXXX", tag.name, [tag.value], version: version)
        }
        switch id {
        case "WXXX":
            return link(tag.value, description: "", version: version)
        case "USLT":
            return described(id, "", [tag.value], language: Data("eng".utf8), version: version)
        default:
            guard id.first == "W" else { return frame(id, text: tag.value, version: version) }
            return latin1(tag.value).map { frame(id, body: $0, version: version) }
                ?? described("TXXX", tag.name, [tag.value], version: version)
        }
    }

    /// The frame a name has in a tag of `version`. The frames 2.4 brought have none in 2.3, but for the
    /// sort orders, which iTunes writes there too. A list of people and their parts is pairs, which one
    /// value typed under its name is not.
    private static func place(_ name: String, version: Int) -> String? {
        guard let id = SoundOtherTags.Form.id3.places[name] else { return nil }
        if name == "ORIGYEAR" { return version >= 4 ? "TDOR" : "TORY" }
        if ["TIPL", "TMCL"].contains(id) { return nil }
        let isNew = ["TDEN", "TDRL", "TDTG", "TMOO", "TPRO", "TSST"].contains(id)
        return isNew && version < 4 ? nil : id
    }

    /// A 2.3 year, with the day and month in `TDAT` beside it for a whole date, "1999-12-31".
    static func yearFrames(_ date: String, version: Int) -> Data {
        let parts = date.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        let isDate = parts.map(\.count) == [4, 2, 2]
            && parts.joined().allSatisfy { $0.isASCII && $0.isNumber }
        guard isDate else { return frame("TYER", text: date, version: version) }
        return frame("TYER", text: parts[0], version: version)
            + frame("TDAT", text: parts[2] + parts[1], version: version)
    }

    // MARK: - Bodies

    /// A text frame holding `values`.
    private static func text(_ id: String, _ values: [String], version: Int) -> Data {
        let encoding = encoding(for: values.joined(), version: version)
        return frame(
            id,
            body: Data([encoding]) + joined(values, encoding: encoding),
            version: version
        )
    }

    /// A `TXXX`, a `COMM` or a `USLT`: the encoding, the language for the two that have one, the
    /// description, then the values.
    private static func described(
        _ id: String,
        _ description: String,
        _ values: [String],
        language: Data = Data(),
        version: Int
    ) -> Data {
        let encoding = encoding(for: description + values.joined(), version: version)
        let body = Data([encoding]) + language + encoded(description, encoding: encoding)
            + terminator(encoding) + joined(values, encoding: encoding)
        return frame(id, body: body, version: version)
    }

    /// A `WXXX`, whose address is Latin-1 whatever its description is in.
    private static func link(_ address: String, description: String, version: Int) -> Data {
        guard let bytes = latin1(address) else {
            let name = description.isEmpty ? ID3v2Tag.names["WXXX"] ?? "WXXX" : description
            return described("TXXX", name, [address], version: version)
        }
        let encoding = encoding(for: description, version: version)
        let body = Data([encoding]) + encoded(description, encoding: encoding) + terminator(encoding) + bytes
        return frame("WXXX", body: body, version: version)
    }

    /// Several values as the reader splits them, each after the last one's terminator.
    private static func joined(_ values: [String], encoding: UInt8) -> Data {
        Data(values.map { encoded($0, encoding: encoding) }.joined(separator: terminator(encoding)))
    }

    private static func latin1(_ text: String) -> Data? {
        text.data(using: .isoLatin1)
    }
}
