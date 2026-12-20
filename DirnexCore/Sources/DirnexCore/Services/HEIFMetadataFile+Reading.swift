/// The box reading half of ``HEIFMetadataFile`` (PLAN.md §M46 ▸ Slice 5): ISO BMFF's boxes, and the
/// item information, locations and references inside `meta`.
extension HEIFMetadataFile {
    // MARK: - Reading boxes

    static func boxes(_ bytes: [UInt8], in range: Range<Int>) throws(Failure) -> [Box] {
        var found: [Box] = []
        var offset = range.lowerBound
        while offset < range.upperBound {
            guard range.upperBound - offset >= 8 else { throw .notHEIF }
            var size = Int(uint(bytes, offset, 4))
            var header = 8
            if size == 1 {
                guard range.upperBound - offset >= 16 else { throw .notHEIF }
                size = Int(clamping: uint(bytes, offset + 8, 8))
                header = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= header, size <= range.upperBound - offset else { throw .notHEIF }
            let type = fourCC(bytes[(offset + 4)..<(offset + 8)])
            found.append(Box(type: type, range: offset..<(offset + size), headerSize: header))
            offset += size
        }
        return found
    }

    static func items(_ bytes: [UInt8], _ iinf: Box) throws(Failure) -> (UInt8, [Item]) {
        let body = iinf.body
        guard body.count >= 6 else { throw .notHEIF }
        let version = bytes[body.lowerBound]
        let start = body.lowerBound + (version == 0 ? 6 : 8)
        guard start <= body.upperBound else { throw .notHEIF }
        var found: [Item] = []
        for box in try boxes(bytes, in: start..<body.upperBound) where box.type == "infe" {
            let at = box.body.lowerBound
            guard box.body.count >= 4, bytes[at] >= 2 else { continue }
            let wide = bytes[at] >= 3
            let idSize = wide ? 4 : 2
            let typeAt = at + 4 + idSize + 2
            guard typeAt + 4 <= box.body.upperBound else { throw .notHEIF }
            let id = UInt32(uint(bytes, at + 4, idSize))
            let type = fourCC(bytes[typeAt..<(typeAt + 4)])
            let strings = bytes[(typeAt + 4)..<box.body.upperBound].split(
                separator: 0,
                omittingEmptySubsequences: false
            )
            let contentType = type == "mime" && strings.count > 1
                ? String(bytes: strings[1], encoding: .utf8) : nil
            found.append(Item(id: id, type: type, contentType: contentType, box: box.range))
        }
        return (version, found)
    }

    static func locations(_ bytes: [UInt8], _ iloc: Box) throws(Failure) -> (
        LocationLayout,
        [Location]
    ) {
        let body = iloc.body
        guard body.count >= 8 else { throw .notHEIF }
        let version = bytes[body.lowerBound]
        let sizes = bytes[body.lowerBound + 4]
        let more = bytes[body.lowerBound + 5]
        let layout = LocationLayout(
            version: version,
            offsetSize: Int(sizes >> 4),
            lengthSize: Int(sizes & 0x0F),
            baseOffsetSize: Int(more >> 4),
            indexSize: version == 1 || version == 2 ? Int(more & 0x0F) : 0
        )
        guard [0, 4, 8].contains(layout.offsetSize), [0, 4, 8].contains(layout.lengthSize),
              [0, 4, 8].contains(layout.baseOffsetSize), [0, 4, 8].contains(layout.indexSize)
        else { throw .notHEIF }
        var cursor = Cursor(bytes: bytes, offset: body.lowerBound + 6, end: body.upperBound)
        let count = try cursor.read(version < 2 ? 2 : 4)
        var found: [Location] = []
        for _ in 0..<count {
            let id = try UInt32(cursor.read(version < 2 ? 2 : 4))
            let method = version == 1 || version == 2 ? try UInt8(cursor.read(2) & 0x0F) : 0
            let reference = try UInt16(cursor.read(2))
            let base = try cursor.read(layout.baseOffsetSize)
            let extentCount = try cursor.read(2)
            var extents: [Extent] = []
            for _ in 0..<extentCount {
                let index = try cursor.read(layout.indexSize)
                let offset = try cursor.read(layout.offsetSize)
                let length = try cursor.read(layout.lengthSize)
                extents.append(Extent(index: index, offset: offset, length: length))
            }
            found.append(Location(
                id: id, constructionMethod: method, dataReferenceIndex: reference, baseOffset: base,
                extents: extents
            ))
        }
        return (layout, found)
    }

    static func references(_ bytes: [UInt8], _ iref: Box) throws(Failure) -> (
        UInt8,
        [Reference]
    ) {
        let body = iref.body
        guard body.count >= 4 else { throw .notHEIF }
        let version = bytes[body.lowerBound]
        let idSize = version == 0 ? 2 : 4
        var found: [Reference] = []
        for box in try boxes(bytes, in: (body.lowerBound + 4)..<body.upperBound) {
            var cursor = Cursor(bytes: bytes, offset: box.body.lowerBound, end: box.body.upperBound)
            let from = try UInt32(cursor.read(idSize))
            let count = try cursor.read(2)
            var to: [UInt32] = []
            for _ in 0..<count {
                try to.append(UInt32(cursor.read(idSize)))
            }
            found.append(Reference(type: box.type, from: from, to: to))
        }
        return (version, found)
    }

    // MARK: - Numbers

    struct Cursor {
        let bytes: [UInt8]
        var offset: Int
        let end: Int

        /// The next `size` bytes as a big-endian number; 0 for a field of no bytes.
        mutating func read(_ size: Int) throws(Failure) -> UInt64 {
            guard size <= end - offset else { throw .notHEIF }
            defer { offset += size }
            return HEIFMetadataFile.uint(bytes, offset, size)
        }
    }

    /// A box's or an item's four-character type; Latin-1 reads any four bytes.
    static func fourCC(_ bytes: ArraySlice<UInt8>) -> String {
        String(bytes: bytes, encoding: .isoLatin1) ?? ""
    }

    static func uint(_ bytes: [UInt8], _ offset: Int, _ size: Int) -> UInt64 {
        (0..<size).reduce(UInt64(0)) { $0 << 8 | UInt64(bytes[offset + $1]) }
    }

    static func bigEndian(_ value: UInt64, _ size: Int) -> [UInt8] {
        (0..<size).map { UInt8(truncatingIfNeeded: value >> (8 * UInt64(size - 1 - $0))) }
    }
}
