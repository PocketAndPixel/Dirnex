import Foundation

/// An ID3v2 tag at the head of an MP3, as stored, for an edit (PLAN.md §M46 ▸ Slice 6): every frame's
/// bytes, each kept as it is unless the edit replaces it, then the padding.
///
/// The frames are found by the reader's own walk (`ID3v2Tag.frameSize`), so the two agree on where each
/// ends, iTunes' plain sizes in 2.4 included, and a frame the reader skips (compressed, encrypted, a
/// `PRIV`) is kept byte for byte.
///
/// **Versions 2.3 and 2.4 are written, each as itself**: 42 of the 45 tags on the development Mac and its
/// share are 2.3 and three 2.4 (probed 2026-12-17). A text goes in Latin-1 where it can, as 239 of those
/// tags' 278 text frames are, and otherwise in UTF-16 in 2.3 and UTF-8 in 2.4. A file with no tag gets a
/// 2.3 one, which every player reads. Refused (`unusualTag`), none of which the share has: 2.2, a tag
/// unsynchronised as a whole, and one with an extended header or a footer.
struct ID3v2TagEdit {
    struct StoredFrame {
        let id: String
        /// Header and body, in the tag's body.
        let range: Range<Int>
    }

    let version: Int
    let flags: UInt8
    /// The tag's ten bytes of header, as stored.
    let header: Data
    /// The tag's body as stored: the frames, then the padding.
    let body: Data
    let frames: [StoredFrame]

    /// The tag at the start of `source`, or `nil` where there is none.
    init?(source: any RandomAccessByteSource) throws {
        let header = try [UInt8](source.read(at: 0, count: 10))
        guard header.count == 10, header.starts(with: Array("ID3".utf8)), (2...4).contains(header[3]),
              header[4] != 0xFF, header[6..<10].allSatisfy({ $0 < 0x80 })
        else { return nil }
        version = Int(header[3])
        flags = header[5]
        self.header = Data(header)
        guard version >= 3, flags & 0xD0 == 0 else { throw SoundEditRefusal.unusualTag }
        let size = ID3v2Tag.synchsafe(header[6..<10])
        body = try source.read(at: 10, count: size)
        guard body.count == size else { throw SoundEditRefusal.unusualTag }
        var reader = BodyReader(source: source, start: 10)
        reader.memory = body
        var frames: [StoredFrame] = []
        var cursor = 0
        while cursor + 10 <= size {
            let head = try [UInt8](reader.bytes(at: cursor, count: 10))
            guard ID3v2Tag.isFrameName(head.prefix(4)) else { break }
            let length = ID3v2Tag.frameSize(
                head,
                version: version,
                at: cursor,
                end: size,
                reader: reader
            )
            guard length >= 0, length <= size - cursor - 10 else { throw SoundEditRefusal.unusualTag }
            frames.append(StoredFrame(
                id: String(bytes: head.prefix(4), encoding: .ascii) ?? "",
                range: cursor..<cursor + 10 + length
            ))
            cursor += 10 + length
        }
        self.frames = frames
    }

    /// How long the tag is in the file: its header and body.
    var length: Int {
        10 + body.count
    }

    /// The tag's bytes as stored.
    var stored: Data {
        header + body
    }

    /// Where the frames end and the padding starts.
    var framesEnd: Int {
        frames.last?.range.upperBound ?? 0
    }

    // MARK: - The entries

    /// The frames as the reader sorts them, read through `tag`, the reader's view of the same tag: each
    /// frame added alone, so its field, rank, values and name are the reader's own.
    func tagEntries(_ tag: ID3v2Tag) throws -> [SoundTagEntry] {
        let byEnd = Dictionary(tag.frames.map { ($0.body.upperBound, $0) }) { first, _ in first }
        return try frames.map { stored in
            let readable = stored.id.first == "T" || stored.id.first == "W" || ["COMM", "USLT"].contains(
                stored.id
            )
            guard readable, !["TSSE", "TDAT", "TIME"].contains(stored.id),
                  let frame = byEnd[stored.range.upperBound]
            else { return SoundTagEntry(field: nil, values: [], listedName: stored.id) }
            var builder = MediaTagsBuilder()
            try tag.add(frame, to: &builder)
            let added = builder.added
            guard let first = added.first else {
                // An empty frame shows nothing, and is replaced with its field's.
                let field = stored.id == "COMM" ? (MediaTagsBuilder.Field.comment, 0) : ID3v2Tag.fields[
                    stored.id
                ]
                return SoundTagEntry(
                    field: field?.0,
                    rank: field?.1 ?? 0,
                    values: [],
                    listedName: stored.id
                )
            }
            return SoundTagEntry(
                field: first.field,
                rank: first.rank,
                values: added.map(\.value),
                listedName: first.name
            )
        }
    }

    // MARK: - Writing

    /// The tag's frames once `edited`'s changed fields, the other tags `other` and `cover` are written into
    /// them, and how the other tags should read. `tag` is the reader's view, for the frames the edit
    /// replaces.
    func editedFrames(
        _ edited: SoundMetadata,
        changes: Set<SoundMetadata.Field>,
        other: SoundOtherTags? = nil,
        original: MediaTags,
        tag: ID3v2Tag,
        cover: CoverPlace? = nil
    ) throws -> (frames: Data, other: SoundOtherTagsOutcome) {
        let entries = try tagEntries(tag)
        let (slots, replaced) = SoundTagEditing.layout(
            entries,
            edited: edited,
            changes: changes,
            original: original
        )
        var removed = Set(replaced.values.flatMap(\.self))
        let others = try SoundOtherTagsPlan(
            other,
            entries: entries,
            replaced: removed,
            original: original
        )
        // A 2.3 date's day and time only complete its year: they go with every year the edit replaces.
        let years = frames.indices.filter { frames[$0].id == "TYER" }
        let changesYear = changes.contains(.date) || years.contains { others.changes[$0] != nil }
        if changesYear, years.allSatisfy({ removed.contains($0) || others.changes[$0] != nil }) {
            removed.formUnion(
                frames.indices.filter { ["TDAT", "TIME", "TRDA"].contains(frames[$0].id) }
            )
        }
        if let gone = cover?.removed { removed.insert(gone) }
        let byEnd = Dictionary(tag.frames.map { ($0.body.upperBound, $0) }) { first, _ in first }
        var data = Data()
        for slot in slots {
            switch slot {
            case let .kept(index):
                if index == cover?.first, let frame = cover?.frame { data += frame }
                guard !removed.contains(index) else { continue }
                if let change = others.changes[index] {
                    let content = try byEnd[frames[index].range.upperBound].map { try tag.content(
                        of: $0
                    ) } ?? Data()
                    data += Self.frames(
                        rewriting: frames[index].id,
                        content: content,
                        change: change,
                        version: version
                    )
                    continue
                }
                data.append(body[body.startIndex + frames[index].range.lowerBound..<body.startIndex
                        + frames[index].range.upperBound])
            case let .field(field):
                let old = (replaced[field] ?? []).compactMap { index -> (SoundTagEntry, Data)? in
                    guard let frame = byEnd[frames[index].range.upperBound] else { return nil }
                    return (entries[index], (try? tag.content(of: frame)) ?? Data())
                }
                data += try Self.frames(
                    for: field,
                    edited: edited.normalized,
                    replacing: old,
                    version: version
                )
            }
        }
        for tag in others.added { data += Self.frame(for: tag, version: version) }
        if cover?.first == nil, let frame = cover?.frame { data += frame }
        return (
            data,
            SoundOtherTagsOutcome(
                others,
                vanishing: SoundTagEditing.vanishing(entries, fields: changes)
            )
        )
    }

    /// The new frames for `field`, from the edit and the frames they replace: a position keeps the
    /// width the old one was written in, and a comment the language and description of the old one.
    static func frames(
        for field: SoundMetadata.Field,
        edited: SoundMetadata,
        replacing old: [(entry: SoundTagEntry, content: Data)],
        version: Int
    ) throws -> Data {
        switch field {
        case .track, .disc:
            let (number, count) = edited.position(field)
            guard let number else {
                if count != nil { throw SoundEditRefusal.countWithoutNumber }
                return Data()
            }
            let previous = old.first?.entry.values.first.map { $0.split(separator: "/").first.map(
                String.init
            ) ?? $0 }
            let text = SoundTagLimits.numberText(number, like: previous) + (
                count.map { "/\($0)" } ?? ""
            )
            return frame(field == .track ? "TRCK" : "TPOS", text: text, version: version)
        case .date:
            guard let date = edited.date else { return Data() }
            return version >= 4
                ? frame("TDRC", text: date, version: version)
                : yearFrames(date, version: version)
        case .comment:
            guard let comment = edited.comment else { return Data() }
            let content = old.first { $0.content.count >= 4 }?.content
            let language = content.map { Data($0.dropFirst().prefix(3)) } ?? Data("eng".utf8)
            let description = content.map { ID3v2Tag.string($0.dropFirst(4), encoding: $0.first ?? 0).0 } ?? ""
            let encoding = encoding(for: description + comment, version: version)
            var body = Data([encoding]) + language
            body += encoded(description, encoding: encoding) + terminator(encoding)
            body += encoded(comment, encoding: encoding)
            return frame("COMM", body: body, version: version)
        default:
            guard let text = edited.text(field), let id = textFrames[field] else { return Data() }
            return frame(id, text: text, version: version)
        }
    }

    private static let textFrames: [SoundMetadata.Field: String] = [
        .title: "TIT2", .artist: "TPE1", .album: "TALB", .albumArtist: "TPE2", .genre: "TCON",
        .composer: "TCOM"
    ]

    /// A text frame holding `text`.
    static func frame(_ id: String, text: String, version: Int) -> Data {
        let encoding = encoding(for: text, version: version)
        return frame(
            id,
            body: Data([encoding]) + encoded(text, encoding: encoding),
            version: version
        )
    }

    /// A frame: its name, its size (plain in 2.3, in seven-bit bytes in 2.4), no flags, and `body`.
    static func frame(_ id: String, body: Data, version: Int) -> Data {
        let size = version >= 4 ? synchsafe(body.count) : bigEndian(body.count)
        return Data(id.utf8) + size + Data([0, 0]) + body
    }

    /// Latin-1 (0) where it holds the text, else UTF-16 after its mark (1) in 2.3 and UTF-8 (3) in 2.4.
    static func encoding(for text: String, version: Int) -> UInt8 {
        if text.canBeConverted(to: .isoLatin1), !text.contains("\0") { return 0 }
        return version >= 4 ? 3 : 1
    }

    static func encoded(_ text: String, encoding: UInt8) -> Data {
        switch encoding {
        case 0: text.data(using: .isoLatin1) ?? Data()
        case 1: Data([0xFF, 0xFE]) + (text.data(using: .utf16LittleEndian) ?? Data())
        default: Data(text.utf8)
        }
    }

    static func terminator(_ encoding: UInt8) -> Data {
        encoding == 1 || encoding == 2 ? Data([0, 0]) : Data([0])
    }
}

// MARK: - The tag

extension ID3v2TagEdit {
    /// A tag's header: "ID3", the version, `flags`, and the body's size in seven-bit bytes.
    static func header(version: Int, flags: UInt8, size: Int) -> Data {
        Data("ID3".utf8) + Data([UInt8(version), 0, flags]) + synchsafe(size)
    }

    /// The tag holding `frames`: in `length` bytes with the rest as padding where they fit, else with 4 KiB
    /// of padding after them.
    static func tag(version: Int, flags: UInt8, frames: Data, length: Int?) -> Data {
        let size: Int = if let length, length - 10 >= frames.count {
            length - 10
        } else {
            frames.count + SoundTagLimits.room
        }
        return header(version: version, flags: flags, size: size) + frames + Data(
            count: size - frames.count
        )
    }

    static func synchsafe(_ value: Int) -> Data {
        Data(
            [
                UInt8(value >> 21 & 0x7F),
                UInt8(value >> 14 & 0x7F),
                UInt8(value >> 7 & 0x7F),
                UInt8(value & 0x7F)
            ]
        )
    }

    static func bigEndian(_ value: Int) -> Data {
        Data(
            [
                UInt8(value >> 24 & 0xFF),
                UInt8(value >> 16 & 0xFF),
                UInt8(value >> 8 & 0xFF),
                UInt8(value & 0xFF)
            ]
        )
    }
}
