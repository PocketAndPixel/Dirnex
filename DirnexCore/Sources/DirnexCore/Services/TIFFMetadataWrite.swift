import Foundation

/// Writing an edit of a TIFF's metadata into every page of it (PLAN.md §M46 ▸ Slice 11; Oleg,
/// 2026-12-19).
///
/// Each page is edited as a JPEG's EXIF block is (``EXIFBlockEditor``), where it lies: a directory or a
/// value that grew goes after the end of the file, and no strip, tile, maker note or other value moves.
/// The pages are taken from the last to the first, so that one whose directory moved is named by the page
/// before it, whether the edit changes that one or not.
enum TIFFMetadataWrite {
    /// The file with `edited` in every page, or `nil` where no page changes. `original` is ImageIO's
    /// reading of the first page with the later ones in it, from which the edit's changes are taken.
    static func rewrite(
        _ file: TIFFMetadataFile,
        edited: PhotoMetadata,
        original: PhotoDetails
    ) throws(PhotoEditRefusal) -> [UInt8]? {
        let changes = PhotoMetadata.Changes(from: PhotoMetadata(original), to: edited)
        let pages = file.pages
        // A page ImageIO did not read is one whose old values nobody has seen.
        guard pages.count == original.laterPages.count + 1 else { throw .unsupportedLayout }
        guard !changes.isEmpty else { return nil }
        let edit = Edit(values: edited.normalized, changes: changes)
        guard let shared = try? file.sharedRanges() else { throw .damagedEXIF }
        var edits = BlockEdits(originalCount: file.bytes.count)
        // Where the page after the one at hand lies, where it moved.
        var moved: UInt32?
        for (offset, details) in zip(pages, [original] + original.laterPages).reversed() {
            guard let block = try? EXIFBlock(page: offset, of: file.bytes) else { throw .damagedEXIF }
            let editor = try editor(block, edit: edit, details: details)
            if editor.hasChanges {
                let made = editor.edits(after: edits, keeping: shared, next: moved)
                edits = made.edits
                moved = made.primary == offset ? nil : UInt32(clamping: made.primary)
            } else if let next = moved, let table = block.directories[.primary]?.tableRange {
                edits.write(EXIFBlock.bytes(of: next, file.order), at: table.upperBound - 4)
                moved = nil
            }
        }
        guard !edits.isEmpty else { return nil }
        if let first = moved { edits.write(EXIFBlock.bytes(of: first, file.order), at: 4) }
        // What a TIFF names, it names in 32 bits.
        guard edits.count <= Int(UInt32.max) else { throw .tooLarge }
        // Room for the whole file at once: grown by its tail, a scan of hundreds of megabytes would take
        // twice as many again for a moment.
        var bytes: [UInt8] = []
        bytes.reserveCapacity(edits.count)
        bytes += file.bytes
        edits.apply(to: &bytes)
        try clear(shared, in: &bytes)
        return bytes
    }

    private struct Edit {
        let values: PhotoMetadata
        let changes: PhotoMetadata.Changes
    }

    /// One page's edit: its date, place and words as EXIF has them, its XMP packet, its IPTC records and
    /// the ones in Photoshop's resources.
    private static func editor(
        _ block: EXIFBlock,
        edit: Edit,
        details: PhotoDetails
    ) throws(PhotoEditRefusal) -> EXIFBlockEditor {
        typealias Tag = TIFFMetadataFile.Tag
        let changes = edit.changes
        var editor = PhotoEXIFEdit.editor(
            block, to: edit.values, changes: changes, orientation: details.orientation
        ) ?? EXIFBlockEditor(block)
        do {
            let held = block.entry(Tag.xmp, in: .primary).map { Data(block.value(of: $0)) }
            let xmp = try PhotoMetadataEdit.xmp(
                held, edited: edit.values, changes: changes, oldDate: details.dateTaken
            )
            if let xmp, xmp != held { set([UInt8](xmp), tag: Tag.xmp, newType: 1, in: &editor) }
            guard changes.dateTaken || changes.words else { return editor }
            let records = block.entry(Tag.iptc, in: .primary).map(block.value(of:))
            let edited = try records.map { bytes throws(PhotoMetadataEdit.Refusal) in
                try PhotoMetadataEdit.iptc(bytes, edited: edit.values, changes: changes)
            }
            if let edited, edited != records { set(edited, tag: Tag.iptc, newType: 7, in: &editor) }
            if let entry = block.entry(Tag.photoshop, in: .primary),
               EXIFBlock.unitSize(entry.type) == 1 {
                let stored = block.value(of: entry)
                let resources = try photoshop(stored, records: records, editedTo: edited, edit: edit)
                if resources != stored { set(resources, tag: Tag.photoshop, newType: 7, in: &editor) }
            }
        } catch {
            throw PhotoEditRefusal(error)
        }
        return editor
    }

    /// Photoshop's resources with the edit in the IPTC records they hold, which ImageIO reads where the
    /// page has none of its own, and with the digest still matching where it matched: it is of the
    /// page's records, without the zeros that fill up the last LONG (probed 2026-12-19 on 508 files).
    private static func photoshop(
        _ stored: [UInt8],
        records: [UInt8]?,
        editedTo edited: [UInt8]?,
        edit: Edit
    ) throws(PhotoMetadataEdit.Refusal) -> [UInt8] {
        // In a TIFF they come without the name an APP13 opens with.
        guard var resources = PhotoshopResources(payload: PhotoshopResources.header + stored) else {
            return stored
        }
        typealias Resource = PhotoshopResources.ResourceID
        let held = resources.data(Resource.iptc)
        if let held {
            let new = try PhotoMetadataEdit.iptc(held, edited: edit.values, changes: edit.changes)
            resources.setData(new, for: Resource.iptc)
        }
        if let digest = resources.data(Resource.iptcDigest), let digested = records ?? held,
           let new = edited ?? resources.data(Resource.iptc) {
            let unpadded = (try? IPTCRecords(digested))?.bytes ?? digested
            if [digested, unpadded].map(IPTCRecords.digest).contains(digest) {
                resources.setData(IPTCRecords.digest(new), for: Resource.iptcDigest)
            }
        }
        return Array(resources.payload.dropFirst(PhotoshopResources.header.count))
    }

    /// Sets a value of bytes, of the type the page has it in. Old Photoshops wrote IPTC as LONGs, whose
    /// bytes stand in their own order whatever the file's (probed 2026-12-19).
    private static func set(
        _ bytes: [UInt8],
        tag: UInt16,
        newType: UInt16,
        in editor: inout EXIFBlockEditor
    ) {
        let type = editor.original.entry(tag, in: .primary)?.type ?? newType
        let unit = EXIFBlock.unitSize(type) == 4 ? 4 : 1
        let padding = (unit - bytes.count % unit) % unit
        let value = EXIFBlockEditor.Value(
            type: unit == 4 || [1, 2, 7].contains(type) ? type : newType,
            count: UInt32((bytes.count + padding) / unit),
            bytes: bytes + [UInt8](repeating: 0, count: padding)
        )
        editor.set(value, tag: tag, in: .primary)
    }

    /// Clears what two pages shared and, once both are edited, nothing uses: each page alone had to leave
    /// it for the other, and an old place would have stayed in the file.
    private static func clear(_ shared: [Range<Int>], in bytes: inout [UInt8]) throws(
        PhotoEditRefusal
    ) {
        guard !shared.isEmpty else { return }
        guard let file = try? TIFFMetadataFile(bytes), let metadata = try? file.metadataRanges() else {
            throw .unsupportedLayout
        }
        let used = metadata + file.pictureRanges
        for range in shared {
            for part in EXIFBlockEditor.Builder.subtract(
                used,
                from: range.clamped(to: 0..<bytes.count)
            ) {
                bytes.replaceSubrange(part, with: repeatElement(0, count: part.count))
            }
        }
    }

    // MARK: - Reading back

    /// Whether `written` is `original` with nothing changed but what an edit may change: the same
    /// directories, every entry but the edited ones as it was stored, and each picture's bytes where they
    /// were.
    static func keepsEverythingElse(_ written: TIFFMetadataFile, original: TIFFMetadataFile) -> Bool {
        let tables = written.directories.tables
        let old = original.directories.tables
        guard tables.count == old.count, written.order == original.order,
              written.pictureRanges == original.pictureRanges
        else { return false }
        for range in original.pictureRanges
            where written.bytes[range] != original.bytes[range] {
            return false
        }
        return zip(tables, old).allSatisfy { table, old in
            guard !table.isSubdirectory else {
                return table == old && values(of: table.entries, in: written)
                    == values(of: old.entries, in: original)
            }
            guard !old.isSubdirectory,
                  let page = try? EXIFBlock(page: table.offset, of: written.bytes),
                  let oldPage = try? EXIFBlock(page: old.offset, of: original.bytes)
            else { return false }
            return keepsEverythingElse(page, in: written, original: oldPage, in: original)
        }
    }

    /// The primary directory's entries an edit writes, with the pointers that follow the directories it
    /// moves.
    private static let editedPrimary: Set<UInt16> = [
        TIFFMetadataFile.Tag.xmp, TIFFMetadataFile.Tag.iptc, TIFFMetadataFile.Tag.photoshop,
        PhotoEXIFEdit.Tag.imageDescription, PhotoEXIFEdit.Tag.artist, PhotoEXIFEdit.Tag.copyright,
        EXIFBlock.PointerTag.exif, EXIFBlock.PointerTag.gps
    ]

    private static let editedEXIF: Set<UInt16> = [
        PhotoEXIFEdit.Tag.dateTimeOriginal, PhotoEXIFEdit.Tag.offsetTimeOriginal,
        PhotoEXIFEdit.Tag.dateTimeDigitized, PhotoEXIFEdit.Tag.offsetTimeDigitized
    ]

    private static func keepsEverythingElse(
        _ page: EXIFBlock,
        in written: TIFFMetadataFile,
        original: EXIFBlock,
        in originalFile: TIFFMetadataFile
    ) -> Bool {
        func values(_ block: EXIFBlock, _ file: TIFFMetadataFile) -> [
            EXIFBlock.DirectoryKind: [Stored]
        ] {
            var kept: [EXIFBlock.DirectoryKind: [Stored]] = [:]
            for (kind, directory) in block.directories where kind != .gps {
                let edited = kind == .primary ? editedPrimary : kind == .exif ? editedEXIF : []
                kept[kind] = self.values(
                    of: directory.entries.filter { !edited.contains($0.tag) },
                    in: file
                )
            }
            return kept
        }
        var new = values(page, written)
        let old = values(original, originalFile)
        // A page that had no EXIF and now has its date there holds the EXIF's version beside it.
        if old[.exif] == nil, new[.exif]?.map(\.entry.tag) == [PhotoEXIFEdit.Tag.exifVersion] {
            new[.exif] = nil
        }
        func others(_ block: EXIFBlock) -> [PhotoshopResources.Resource]? {
            guard let entry = block.entry(TIFFMetadataFile.Tag.photoshop, in: .primary) else { return nil }
            let edited: Set<UInt16> = [
                PhotoshopResources.ResourceID.iptc, PhotoshopResources.ResourceID.iptcDigest
            ]
            return PhotoshopResources(payload: PhotoshopResources.header + block.value(of: entry))?
                .resources.filter { !edited.contains($0.id) }
        }
        return new == old && others(page) == others(original)
    }

    /// An entry as stored, its four bytes saying where its value lies, with the value.
    private struct Stored: Equatable {
        let entry: EXIFBlock.Entry
        let value: ArraySlice<UInt8>
    }

    private static func values(of entries: [EXIFBlock.Entry], in file: TIFFMetadataFile) -> [Stored] {
        entries.map { entry in
            let range = EXIFBlock.valueRange(of: entry, in: file.bytes, file.order)
            return Stored(entry: entry, value: range.map { file.bytes[$0] } ?? [])
        }
    }
}
