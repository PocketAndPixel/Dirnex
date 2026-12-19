/// Writing a HEIF's new EXIF and XMP items into a new file's bytes (PLAN.md §M46 ▸ Slice 5).
///
/// The new items' bytes go after the end of the file, in its last `mdat`; the old ones are set to zero,
/// so a place taken away is gone from the file. `meta` is built again around them: an `infe` and an
/// `iref` for an item the file did not have (the iPhone's has no XMP for its primary picture), and an
/// `iloc` whose every offset follows the boxes it points into, since `meta` comes before `mdat` in every
/// HEIC here and changes size. Every other box, and every other item's bytes, are copied as they were.
enum HEIFMetadataWrite {
    enum Refusal: Error, Equatable {
        /// A picture sequence, metadata kept anywhere but in an `mdat` of this file, an item whose
        /// bytes cross from one box into another, or a box that would outgrow its size.
        case unsupportedLayout
    }

    typealias File = HEIFMetadataFile

    /// The file with `copies` in place of the ones it holds; the original bytes where they are the same.
    static func rewrite(_ file: HEIFMetadataFile, with copies: PhotoMetadataCopies) throws(Refusal) -> [
        UInt8
    ] {
        guard !file.boxes.contains(where: { $0.type == "moov" }) else { throw .unsupportedLayout }
        let old = file.copies
        var payloads: [UInt32: [UInt8]] = [:]
        var added: [NewItem] = []
        var nextID = (file.items.map(\.id) + file.locations.map(\.id)).max() ?? 0
        if let exif = copies.exif, exif != old.exif {
            if let item = file.exifItem, let data = file.data(of: item.id),
               let prefix = File.exifPrefixLength(data) {
                payloads[item.id] = Array(data[..<prefix]) + exif
            } else {
                nextID += 1
                added.append(NewItem(id: nextID, type: File.exifType, contentType: nil))
                payloads[nextID] = [0, 0, 0, 6] + JPEGMetadataFile.exifHeader + exif
            }
        }
        if let xmp = copies.xmp, xmp != old.xmp {
            if let item = file.xmpItem {
                payloads[item.id] = [UInt8](xmp)
            } else {
                nextID += 1
                added.append(NewItem(id: nextID, type: "mime", contentType: File.xmpContentType))
                payloads[nextID] = [UInt8](xmp)
            }
        }
        guard !payloads.isEmpty else { return file.bytes }
        var bytes = try clearing(file, replaced: Set(payloads.keys).subtracting(added.map(\.id)))
        var appended: [UInt8] = []
        var placed: [UInt32: Placed] = [:]
        for id in payloads.keys.sorted() {
            let payload = payloads[id] ?? []
            placed[id] = Placed(position: appended.count, length: payload.count)
            appended += payload
        }
        let narrow = File.LocationLayout(
            version: max(file.layout.version, nextID > 0xFFFF ? 2 : 0),
            offsetSize: max(file.layout.offsetSize, 4),
            lengthSize: max(file.layout.lengthSize, 4),
            baseOffsetSize: file.layout.baseOffsetSize,
            indexSize: file.layout.indexSize
        )
        let wide = File.LocationLayout(
            version: narrow.version, offsetSize: 8, lengthSize: 8,
            baseOffsetSize: narrow.baseOffsetSize == 0 ? 0 : 8, indexSize: narrow.indexSize
        )
        let layout = Layout(file: file)
        for sizes in [narrow, wide] {
            // `meta`'s size depends on the fields' widths and not on their values, so a first build at
            // any size says where everything after it lands.
            let first = try metaBox(file, sizes: sizes, layout: layout, placed: placed, added: added)
            let meta = try metaBox(
                file, sizes: sizes, layout: layout.with(metaSize: first.bytes.count),
                placed: placed, added: added
            )
            guard meta.fits, meta.bytes.count == first.bytes.count else { continue }
            return try assemble(file, bytes: &bytes, meta: meta.bytes, appended: appended)
        }
        throw .unsupportedLayout
    }

    /// Where a new payload lies among the bytes added at the end.
    struct Placed {
        let position: Int
        let length: Int
    }

    struct NewItem {
        let id: UInt32
        let type: String
        let contentType: String?
    }

    /// The file's bytes with every byte only the replaced items held set to zero.
    private static func clearing(_ file: HEIFMetadataFile, replaced: Set<UInt32>) throws(Refusal) -> [
        UInt8
    ] {
        var bytes = file.bytes
        var kept: [Range<Int>] = []
        for location in file.locations where !replaced.contains(location.id) {
            kept += file.fileRanges(of: location.id) ?? []
        }
        for id in replaced {
            guard let location = file.location(of: id), location.constructionMethod == 0,
                  location.dataReferenceIndex == 0, let ranges = file.fileRanges(of: id)
            else { throw .unsupportedLayout }
            for range in ranges {
                for part in clearedParts(of: range, keeping: kept) {
                    bytes.replaceSubrange(part, with: repeatElement(0, count: part.count))
                }
            }
        }
        return bytes
    }

    private static func clearedParts(of range: Range<Int>, keeping kept: [Range<Int>]) -> [
        Range<Int>
    ] {
        var parts = [range]
        for cut in kept {
            parts = parts.flatMap { part -> [Range<Int>] in
                guard part.overlaps(cut) else { return [part] }
                return [
                    part.lowerBound..<max(part.lowerBound, cut.lowerBound),
                    min(part.upperBound, cut.upperBound)..<part.upperBound
                ].filter { !$0.isEmpty }
            }
        }
        return parts
    }

    // MARK: - Where the boxes go

    /// Where each top-level box starts in the new file, given `meta`'s new size.
    struct Layout {
        let file: HEIFMetadataFile
        var metaSize = 0

        func with(metaSize: Int) -> Layout {
            var layout = self
            layout.metaSize = metaSize
            return layout
        }

        /// Whether the new items go into the file's last box, an `mdat`, rather than one added after it.
        var extendsLast: Bool {
            file.boxes.last?.type == "mdat"
        }

        func newStart(of index: Int) -> Int {
            file.boxes[..<index].reduce(0) { $0 + ($1 == file.meta ? metaSize : $1.range.count) }
        }

        /// Where the new items' bytes start.
        var appendedStart: Int {
            let end = newStart(of: file.boxes.count)
            return extendsLast ? end : end + 8
        }

        /// Where the byte at `offset` of the old file is in the new one, `nil` inside `meta` or past
        /// every box.
        func moved(_ offset: UInt64) -> UInt64? {
            guard let index = file.boxes.firstIndex(
                      where: { $0.range.contains(Int(clamping: offset)) }
                  ),
                  file.boxes[index] != file.meta
            else { return nil }
            let delta = newStart(of: index) - file.boxes[index].range.lowerBound
            return UInt64(Int(clamping: offset) + delta)
        }

        /// The box `offset` lies in.
        func box(of offset: UInt64) -> Int? {
            file.boxes.firstIndex { $0.range.contains(Int(clamping: offset)) }
        }
    }

    // MARK: - The file

    private static func assemble(
        _ file: HEIFMetadataFile,
        bytes: inout [UInt8],
        meta: [UInt8],
        appended: [UInt8]
    ) throws(Refusal) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count + appended.count + meta.count)
        for (index, box) in file.boxes.enumerated() {
            if box == file.meta {
                out += meta
            } else if index == file.boxes.count - 1, box.type == "mdat" {
                out += try grown(box, bytes: bytes, by: appended.count) + bytes[box.body] + appended
            } else {
                out += bytes[box.range]
            }
        }
        if file.boxes.last?.type != "mdat" {
            guard appended.count + 8 <= UInt32.max else { throw .unsupportedLayout }
            out += box("mdat", appended)
        }
        return out
    }

    /// The last box's header with its size grown: one written as 0, "to the end of the file", stays so.
    private static func grown(_ box: HEIFMetadataFile.Box, bytes: [UInt8], by count: Int) throws(
        Refusal
    ) -> [UInt8] {
        let start = box.range.lowerBound
        var header = Array(bytes[start..<(start + box.headerSize)])
        if box.headerSize == 16 {
            header.replaceSubrange(8..<16, with: File.bigEndian(UInt64(box.range.count + count), 8))
        } else if File.uint(bytes, start, 4) != 0 {
            let size = box.range.count + count
            guard size <= UInt32.max else { throw .unsupportedLayout }
            header.replaceSubrange(0..<4, with: File.bigEndian(UInt64(size), 4))
        }
        return header
    }

    static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
        File.bigEndian(UInt64(body.count + 8), 4) + Array(type.utf8) + body
    }
}
