/// Writing a photo's date, place and words into its EXIF (PLAN.md §M46 ▸ Slice 5).
///
/// **The date and the place are always written here**, a block made for a file that has none, since
/// ImageIO reads EXIF's first: a date written into XMP alone read back as the old one (probed
/// 2026-12-16). **The caption, the creators and the copyright only where the file already has them**
/// (`ImageDescription`, `Artist`, `Copyright`), since there too EXIF's copy wins over XMP's, and a file
/// without them is read from XMP.
enum PhotoEXIFEdit {
    enum Tag {
        static let imageDescription: UInt16 = 0x010E
        static let orientation: UInt16 = 0x0112
        static let artist: UInt16 = 0x013B
        static let copyright: UInt16 = 0x8298
        static let exifVersion: UInt16 = 0x9000
        static let dateTimeOriginal: UInt16 = 0x9003
        static let dateTimeDigitized: UInt16 = 0x9004
        static let offsetTimeOriginal: UInt16 = 0x9011
        static let offsetTimeDigitized: UInt16 = 0x9012
    }

    enum GPSTag {
        static let version: UInt16 = 0x0000
        static let latitudeRef: UInt16 = 0x0001
        static let latitude: UInt16 = 0x0002
        static let longitudeRef: UInt16 = 0x0003
        static let longitude: UInt16 = 0x0004
        static let altitudeRef: UInt16 = 0x0005
        static let altitude: UInt16 = 0x0006
    }

    /// The EXIF block with the edit in it, or `nil` where the edit leaves EXIF as it is: it changes
    /// nothing EXIF holds, or the file has no EXIF and the edit needs none.
    ///
    /// `orientation` is the one ImageIO read, written into a block made new where it is not 1, so a
    /// picture XMP turned is turned the same once it has EXIF. `addsArtist` writes the creators here even
    /// where the file has none here, which a PNG needs (``PNGMetadataWrite``).
    static func edit(
        _ block: EXIFBlock?,
        to edited: PhotoMetadata,
        changes: PhotoMetadata.Changes,
        orientation: Int,
        addsArtist: Bool = false
    ) -> [UInt8]? {
        editor(
            block, to: edited, changes: changes, orientation: orientation, addsArtist: addsArtist
        )?.build()
    }

    /// The same, as the editor that writes it, for a TIFF, whose XMP and IPTC are entries of the same
    /// directory (``TIFFMetadataWrite``).
    static func editor(
        _ block: EXIFBlock?,
        to edited: PhotoMetadata,
        changes: PhotoMetadata.Changes,
        orientation: Int,
        addsArtist: Bool = false
    ) -> EXIFBlockEditor? {
        let edited = edited.normalized
        let addsArtist = addsArtist && changes.creators && !edited.creators.isEmpty
        let needsBlock = (changes.dateTaken && edited.dateTaken != nil)
            || (changes.location && edited.location != nil) || addsArtist
        guard block != nil || needsBlock else { return nil }
        var editor = block.map(EXIFBlockEditor.init) ?? .empty()
        let order = editor.order
        if block == nil, orientation != 1, (1...8).contains(orientation) {
            editor.set(.short(UInt16(orientation), order), tag: Tag.orientation, in: .primary)
        }
        if changes.dateTaken {
            setDate(edited.dateTaken, block: block, editor: &editor)
        }
        if changes.location {
            setLocation(edited.location, block: block, editor: &editor)
        }
        // Each where the file has it, since there EXIF's copy wins over XMP's.
        func setText(_ text: String?, tag: UInt16, changed: Bool) {
            guard changed, block?.entry(tag, in: .primary) != nil else { return }
            editor.set(text.map(EXIFBlockEditor.Value.text), tag: tag, in: .primary)
        }
        setText(edited.caption, tag: Tag.imageDescription, changed: changes.caption)
        setText(edited.copyright, tag: Tag.copyright, changed: changes.copyright)
        let creators = edited.creators.isEmpty ? nil : edited.creators.joined(separator: "; ")
        if addsArtist, let creators {
            editor.set(.text(creators), tag: Tag.artist, in: .primary)
        } else {
            setText(creators, tag: Tag.artist, changed: changes.creators)
        }
        return editor.hasChanges ? editor : nil
    }

    // MARK: - The date

    /// Sets the date taken, and the digitized date with it where the two were the same, which a
    /// camera's are. A date cleared takes both away, or the digitized one would read as the date taken.
    private static func setDate(_ date: PhotoDate?, block: EXIFBlock?, editor: inout EXIFBlockEditor) {
        let follows = block.map { block in
            let clocks = block.text(Tag.dateTimeDigitized, in: .exif) == block.text(
                Tag.dateTimeOriginal,
                in: .exif
            )
            let offsets = block.text(Tag.offsetTimeDigitized, in: .exif)
                == block.text(Tag.offsetTimeOriginal, in: .exif)
            return clocks && offsets
        } ?? false
        guard let date else {
            let dates = [
                Tag.dateTimeOriginal,
                Tag.offsetTimeOriginal,
                Tag.dateTimeDigitized,
                Tag.offsetTimeDigitized
            ]
            for tag in dates where block?.entry(tag, in: .exif) != nil {
                editor.set(nil, tag: tag, in: .exif)
            }
            return
        }
        let clock = EXIFBlockEditor.Value.text(exifText(date))
        let offset = date.utcOffset.map { EXIFBlockEditor.Value.text(offsetText($0)) }
        editor.set(clock, tag: Tag.dateTimeOriginal, in: .exif)
        setOffset(offset, tag: Tag.offsetTimeOriginal, block: block, editor: &editor)
        if follows, block?.entry(Tag.dateTimeDigitized, in: .exif) != nil {
            editor.set(clock, tag: Tag.dateTimeDigitized, in: .exif)
            setOffset(offset, tag: Tag.offsetTimeDigitized, block: block, editor: &editor)
        }
        if block?.directories[.exif] == nil {
            editor.set(.undefined(Array("0232".utf8)), tag: Tag.exifVersion, in: .exif)
        }
    }

    private static func setOffset(
        _ offset: EXIFBlockEditor.Value?,
        tag: UInt16,
        block: EXIFBlock?,
        editor: inout EXIFBlockEditor
    ) {
        guard offset != nil || block?.entry(tag, in: .exif) != nil else { return }
        editor.set(offset, tag: tag, in: .exif)
    }

    /// "2026:09:15 12:54:44", midnight where the date has no time of day.
    static func exifText(_ date: PhotoDate) -> String {
        "\(digits(date.year, 4)):\(digits(date.month, 2)):\(digits(date.day, 2)) "
            + "\(digits(date.hour ?? 0, 2)):\(digits(date.minute ?? 0, 2)):\(digits(date.second ?? 0, 2))"
    }

    /// "+03:00", "-05:30".
    static func offsetText(_ seconds: Int) -> String {
        let minutes = abs(seconds) / 60
        return (seconds < 0 ? "-" : "+") + digits(minutes / 60, 2) + ":" + digits(minutes % 60, 2)
    }

    static func digits(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: max(0, width - text.count)) + text
    }

    // MARK: - The place

    /// Writes the place as a new GPS record, or takes the old one away with every byte of it.
    private static func setLocation(
        _ location: PhotoLocation?,
        block: EXIFBlock?,
        editor: inout EXIFBlockEditor
    ) {
        guard let location else {
            if block?.directories[.gps] != nil { try? editor.remove(.gps) }
            return
        }
        let order = editor.order
        var entries: [UInt16: EXIFBlockEditor.Value] = [
            GPSTag.version: .bytes([2, 3, 0, 0]),
            GPSTag.latitudeRef: .text(location.latitude < 0 ? "S" : "N"),
            GPSTag.latitude: .rationals(sexagesimal(location.latitude), order),
            GPSTag.longitudeRef: .text(location.longitude < 0 ? "W" : "E"),
            GPSTag.longitude: .rationals(sexagesimal(location.longitude), order)
        ]
        if let altitude = location.altitude {
            entries[GPSTag.altitudeRef] = .bytes([altitude < 0 ? 1 : 0])
            let centimetres = UInt32(min((abs(altitude) * 100).rounded(), Double(UInt32.max)))
            entries[GPSTag.altitude] = .rationals([(centimetres, UInt32(100))], order)
        }
        try? editor.replace(.gps, with: entries)
    }

    /// A coordinate as degrees, minutes and seconds to a ten-thousandth, about 3 mm: what EXIF's three
    /// rationals hold.
    static func sexagesimal(_ value: Double) -> [(UInt32, UInt32)] {
        let units = UInt64((abs(value) * 3600 * 10000).rounded())
        let degrees = units / (3600 * 10000)
        let minutes = units % (3600 * 10000) / (60 * 10000)
        let seconds = units % (60 * 10000)
        return [(UInt32(degrees), 1), (UInt32(minutes), 1), (UInt32(seconds), 10000)]
    }
}
