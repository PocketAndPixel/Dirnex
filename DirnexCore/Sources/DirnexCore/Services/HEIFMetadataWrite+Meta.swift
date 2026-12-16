/// Building a HEIF's `meta` box again around its new items (PLAN.md §M46 ▸ Slice 5): ``HEIFMetadataWrite``'s
/// `iinf`, `iref` and `iloc`, every other child copied as it was.
extension HEIFMetadataWrite {
    static func metaBox(
        _ file: HEIFMetadataFile,
        sizes: HEIFMetadataFile.LocationLayout,
        layout: Layout,
        placed: [UInt32: Placed],
        added: [NewItem]
    ) throws(Refusal) -> (bytes: [UInt8], fits: Bool) {
        var children: [UInt8] = []
        var fits = true
        let needsReference = !added.isEmpty
        for child in file.metaChildren {
            switch child.type {
            case "iinf":
                children += itemInfo(file, child: child, added: added)
                if needsReference, file.irefVersion == nil { children += references(
                    file,
                    added: added
                ) }
            case "iloc":
                let location = try itemLocations(
                    file,
                    sizes: sizes,
                    layout: layout,
                    placed: placed,
                    added: added
                )
                children += location.bytes
                fits = fits && location.fits
            case "iref":
                children += needsReference ? references(file, added: added) : Array(
                    file.bytes[child.range]
                )
            default:
                children += file.bytes[child.range]
            }
        }
        let body = Array(file.bytes[file.meta.body.lowerBound..<(file.meta.body.lowerBound + 4)]) + children
        return (box("meta", body), fits)
    }

    private static func itemInfo(
        _ file: HEIFMetadataFile,
        child: HEIFMetadataFile.Box,
        added: [NewItem]
    ) -> [UInt8] {
        let version = file.iinfVersion
        let countSize = version == 0 ? 2 : 4
        let start = child.body.lowerBound + 4 + countSize
        let count = UInt64(file.items.count + added.count)
        let wide = version == 0 && count > 0xFFFF
        let entries = Array(file.bytes[start..<child.body.upperBound]) + added.flatMap { item in
            let idSize = item.id > 0xFFFF ? 4 : 2
            // Version 2 or 3, hidden, as every metadata item here is.
            var body: [UInt8] = [idSize == 2 ? 2 : 3, 0, 0, 1]
            body += File.bigEndian(UInt64(item.id), idSize) + [0, 0] + Array(item.type.utf8) + [0]
            if let contentType = item.contentType { body += Array(contentType.utf8) + [0] }
            return box("infe", body)
        }
        let header: [UInt8] = wide ? [1, 0, 0, 0] + File.bigEndian(count, 4)
            : Array(file.bytes[child.body.lowerBound..<(child.body.lowerBound + 4)]) + File.bigEndian(
                count,
                countSize
            )
        return box("iinf", header + entries)
    }

    private static func references(_ file: HEIFMetadataFile, added: [NewItem]) -> [UInt8] {
        let newReferences = added.map { HEIFMetadataFile.Reference(
            type: "cdsc",
            from: $0.id,
            to: [file.primary]
        ) }
        let wide = file.irefVersion == 1 || (file.references + newReferences).contains { reference in
            reference.from > 0xFFFF || reference.to.contains { $0 > 0xFFFF }
        }
        let idSize = wide ? 4 : 2
        if !wide, let iref = file.metaChildren.first(where: { $0.type == "iref" }) {
            // The stored references as they were, and the new ones after them.
            return box(
                "iref",
                Array(file.bytes[iref.body]) + newReferences.flatMap { encode($0, idSize: 2) }
            )
        }
        let all = file.references + newReferences
        return box("iref", [wide ? 1 : 0, 0, 0, 0] + all.flatMap { encode($0, idSize: idSize) })
    }

    private static func encode(_ reference: HEIFMetadataFile.Reference, idSize: Int) -> [UInt8] {
        box(
            reference.type,
            File.bigEndian(UInt64(reference.from), idSize) + File.bigEndian(
                UInt64(reference.to.count),
                2
            )
                + reference.to.flatMap { File.bigEndian(UInt64($0), idSize) }
        )
    }

    private static func itemLocations(
        _ file: HEIFMetadataFile,
        sizes: HEIFMetadataFile.LocationLayout,
        layout: Layout,
        placed: [UInt32: Placed],
        added: [NewItem]
    ) throws(Refusal) -> (bytes: [UInt8], fits: Bool) {
        var fits = true
        func field(_ value: UInt64, _ size: Int) -> [UInt8] {
            if size < 8, value >> (8 * UInt64(size)) != 0 { fits = false }
            return File.bigEndian(value, size)
        }
        let version = sizes.version
        let idSize = version < 2 ? 2 : 4
        let all = file.locations + added.map {
            HEIFMetadataFile.Location(
                id: $0.id,
                constructionMethod: 0,
                dataReferenceIndex: 0,
                baseOffset: 0,
                extents: []
            )
        }
        var body: [UInt8] = [
            version,
            0,
            0,
            0,
            UInt8(sizes.offsetSize << 4 | sizes.lengthSize),
            UInt8(sizes.baseOffsetSize << 4 | (version == 0 ? 0 : sizes.indexSize))
        ]
        body += field(UInt64(all.count), version < 2 ? 2 : 4)
        for location in all {
            var base = location.baseOffset
            var extents = location.extents
            if let place = placed[location.id] {
                base = 0
                extents = [HEIFMetadataFile.Extent(
                    index: 0,
                    offset: UInt64(layout.appendedStart + place.position),
                    length: UInt64(place.length)
                )]
            } else if location.constructionMethod == 0, location.dataReferenceIndex == 0 {
                (base, extents) = try moved(location, layout: layout, baseSize: sizes.baseOffsetSize)
            }
            body += field(UInt64(location.id), idSize)
            if version == 1 || version == 2 { body += field(UInt64(location.constructionMethod), 2) }
            body += field(UInt64(location.dataReferenceIndex), 2) + field(base, sizes.baseOffsetSize)
            body += field(UInt64(extents.count), 2)
            for extent in extents {
                if version == 1 || version == 2 { body += field(extent.index, sizes.indexSize) }
                body += field(extent.offset, sizes.offsetSize) + field(
                    extent.length,
                    sizes.lengthSize
                )
            }
        }
        return (box("iloc", body), fits)
    }

    /// An item's place after the boxes before it changed size: the base moves with the box it points into
    /// where the file uses one, else each extent moves with its own box.
    private static func moved(
        _ location: HEIFMetadataFile.Location,
        layout: Layout,
        baseSize: Int
    ) throws(Refusal) -> (UInt64, [HEIFMetadataFile.Extent]) {
        if baseSize > 0, location.baseOffset != 0 {
            let boxes = Set(location.extents.map { layout.box(of: location.baseOffset + $0.offset) })
            guard boxes.count <= 1, let base = layout.moved(location.baseOffset),
                  boxes.first.map({ $0 == layout.box(of: location.baseOffset) }) ?? true
            else { throw .unsupportedLayout }
            return (base, location.extents)
        }
        let extents = try location.extents.map { extent throws(Refusal) in
            guard let offset = layout.moved(location.baseOffset + extent.offset) else { throw .unsupportedLayout }
            return HEIFMetadataFile.Extent(
                index: extent.index,
                offset: offset - location.baseOffset,
                length: extent.length
            )
        }
        return (location.baseOffset, extents)
    }
}
