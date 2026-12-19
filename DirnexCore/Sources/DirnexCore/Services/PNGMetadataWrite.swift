import Foundation

/// Writing an edit of a PNG's metadata (PLAN.md §M46 ▸ Slice 11). The EXIF block and the XMP packet are
/// edited as a JPEG's are, each chunk replaced where it was, and one the file did not have goes before the
/// picture's data. Of the texts, only the ones the file has are written: ImageIO reads them where XMP says
/// nothing.
enum PNGMetadataWrite {
    /// The file with `edited` in it, or `nil` where the edit changes nothing it holds.
    static func rewrite(
        _ file: PNGMetadataFile,
        edited: PhotoMetadata,
        original: PhotoDetails
    ) throws(PhotoEditRefusal) -> [UInt8]? {
        let changes = PhotoMetadata.Changes(from: PhotoMetadata(original), to: edited)
        guard !changes.isEmpty else { return nil }
        guard !file.hasUnsupportedLayout else { throw .unsupportedLayout }
        let copies: PhotoMetadataCopies
        do {
            // Of several creators in a PNG's XMP, ImageIO reads only the first unless EXIF names them too
            // (probed 2026-12-19).
            copies = try PhotoMetadataEdit.apply(
                edited, original: original, to: file.copies,
                addsArtist: edited.normalized.creators.count > 1
            )
        } catch {
            throw PhotoEditRefusal(error)
        }
        // What each chunk becomes, empty for one taken out.
        var replaced = textEdits(file, edited: edited.normalized, changes: changes)
        var added: [UInt8] = []
        func place(
            _ bytes: [UInt8],
            _ chunk: (PNGMetadataFile.Form) -> [UInt8],
            at copy: PNGMetadataFile.Copy?
        ) {
            guard copy?.bytes != bytes else { return }
            let made = chunk(copy?.form ?? .chunk)
            if let copy { replaced[copy.index] = made } else { added += made }
        }
        if let exif = copies.exif {
            place(exif, { form in
                guard case let .profile(prefix) = form else { return PNGMetadataFile.chunk(
                    "eXIf",
                    exif
                ) }
                return PNGText.profile("exif", prefix + exif)
            }, at: file.exif)
        }
        if let xmp = copies.xmp.map({ [UInt8]($0) }) {
            place(xmp, { form in
                form == .chunk ? PNGText.international(PNGMetadataFile.xmpKeyword, xmp)
                    : PNGText.profile("xmp", xmp)
            }, at: file.xmp)
        }
        guard !replaced.isEmpty || !added.isEmpty else { return nil }
        // A chunk's length is 31 bits.
        let chunkLimit = Int(Int32.max)
        guard added.count <= chunkLimit, replaced.values.allSatisfy({ $0.count <= chunkLimit }) else {
            throw .tooLarge
        }
        var bytes = PNGMetadataFile.signature
        bytes.reserveCapacity(
            file.bytes.count + added.count + replaced.values.map(\.count).reduce(0, +)
        )
        let insertion = file.insertionIndex
        for (index, chunk) in file.chunks.enumerated() {
            if index == insertion { bytes += added }
            if let new = replaced[index] { bytes += new } else { bytes += file.bytes[chunk.range] }
        }
        return bytes + file.trailing
    }

    // MARK: - Texts

    /// The keywords PNG names for what Get Info edits, and the names ImageMagick repeats a file's EXIF and
    /// XMP under, which no one reads as the picture's own and which would go on saying the old thing.
    private struct Field {
        let keywords: [String]
        let echoes: [String]
        let text: String?
    }

    private static func fields(_ edited: PhotoMetadata, _ changes: PhotoMetadata.Changes) -> [Field] {
        var fields: [Field] = []
        func add(_ changed: Bool, _ keywords: [String], echoes: [String], _ text: String?) {
            if changed { fields.append(Field(keywords: keywords, echoes: echoes, text: text)) }
        }
        add(changes.title, ["Title"], echoes: ["dc:title"], edited.title)
        add(
            changes.caption, ["Description"], echoes: ["dc:description", "exif:ImageDescription"],
            edited.caption
        )
        let creators = edited.creators.isEmpty ? nil : edited.creators.joined(separator: "; ")
        add(changes.creators, ["Author", "Artist"], echoes: ["dc:creator", "exif:Artist"], creators)
        add(
            changes.copyright,
            ["Copyright"],
            echoes: ["dc:rights", "exif:Copyright"],
            edited.copyright
        )
        add(changes.keywords, [], echoes: ["dc:subject"], nil)
        add(changes.rating, [], echoes: ["xmp:Rating"], nil)
        add(
            changes.dateTaken, ["Creation Time"],
            echoes: [
                "exif:DateTimeOriginal", "exif:DateTimeDigitized", "exif:OffsetTimeOriginal",
                "exif:OffsetTimeDigitized", "photoshop:DateCreated", "xmp:CreateDate"
            ],
            edited.dateTaken.map(creationTime)
        )
        return fields
    }

    /// What each text an edit changes becomes: the first of a keyword says the new value, where there is
    /// one, and any after it goes.
    private static func textEdits(
        _ file: PNGMetadataFile,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes
    ) -> [Int: [UInt8]] {
        let fields = fields(edited, changes)
        var written: Set<String> = []
        var edits: [Int: [UInt8]] = [:]
        for (index, text) in file.texts.sorted(by: { $0.key < $1.key }) {
            if let field = fields.first(where: { $0.keywords.contains(text.keyword) }) {
                let isFirst = written.insert(text.keyword).inserted
                edits[index] = isFirst ? field.text.map { PNGText.chunk(text.keyword, $0) } ?? [] : [
                ]
            } else if fields.contains(where: { $0.echoes.contains(text.keyword) })
                || (changes.location && text.keyword.hasPrefix("exif:GPS")) {
                edits[index] = []
            }
        }
        return edits
    }

    /// "Thu, 04 Apr 2004 04:04:04 +0400", as PNG asks a creation time to be written (RFC 1123), without
    /// an offset where the date has none.
    static func creationTime(_ date: PhotoDate) -> String {
        let days = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
        let months = [
            "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"
        ]
        let digits = PhotoEXIFEdit.digits
        let offset = date.utcOffset.map {
            " " + PhotoEXIFEdit.offsetText($0).replacingOccurrences(of: ":", with: "")
        }
        // Sakamoto's day of the week: the months' offsets in a year counted from March.
        let shifts = [0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4]
        let month = min(max(date.month, 1), 12)
        let year = month < 3 ? date.year - 1 : date.year
        let day = (year + year / 4 - year / 100 + year / 400 + shifts[month - 1] + date.day) % 7
        return "\(days[max(day, 0)]), \(digits(date.day, 2)) \(months[month - 1]) \(digits(date.year, 4)) "
            + "\(digits(date.hour ?? 0, 2)):\(digits(date.minute ?? 0, 2)):\(digits(date.second ?? 0, 2))"
            + (offset ?? "")
    }

    // MARK: - Reading back

    /// Whether `written` is `original` with nothing changed but what an edit may change: every chunk but
    /// the EXIF block, the XMP packet and the texts the fields are in, in its order and byte for byte,
    /// what follows `IEND`, and EXIF and XMP each held once at most.
    static func keepsEverythingElse(_ written: PNGMetadataFile, original: PNGMetadataFile) -> Bool {
        func others(_ file: PNGMetadataFile) -> [ArraySlice<UInt8>] {
            file.chunks.enumerated().filter { index, _ in
                index != file.exif?.index && index != file.xmp?.index
                    && !(file.texts[index].map { mayChange($0.keyword) } ?? false)
            }.map { file.bytes[$0.element.range] }
        }
        return others(written) == others(original) && written.trailing == original.trailing
            && !written.hasUnsupportedLayout
    }

    private static func mayChange(_ keyword: String) -> Bool {
        let all = fields(PhotoMetadata(), .all)
        return keyword.hasPrefix("exif:GPS")
            || all.contains { $0.keywords.contains(keyword) || $0.echoes.contains(keyword) }
    }
}
