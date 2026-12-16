import Foundation

/// A JPEG's head, the segments before its scan, read for an edit of its metadata (PLAN.md §M46 ▸ Slice 5).
///
/// An edit replaces three segments, EXIF's APP1, XMP's APP1 and Photoshop's APP13, and copies every
/// other one and everything from the scan on byte for byte. ImageIO's own rewrite dropped what it did
/// not know: a Motorola phone's APP6 segments, a GoPro's, comments, and every maker note (probed
/// 2026-12-16).
struct JPEGMetadataFile: Sendable {
    struct Segment: Equatable, Sendable {
        let marker: UInt8
        /// The whole segment, its marker included.
        let range: Range<Int>
        /// What follows its length.
        var payload: Range<Int> {
            (range.lowerBound + 4)..<range.upperBound
        }
    }

    enum Failure: Error, Equatable {
        /// No SOI, or a marker or a length that does not read before the scan.
        case notJPEG
    }

    static let exifHeader = Array("Exif\0\0".utf8)
    static let xmpHeader = Array("http://ns.adobe.com/xap/1.0/\0".utf8)
    static let mpfHeader = Array("MPF\0".utf8)

    let bytes: [UInt8]
    /// Every segment between SOI and the scan, in order.
    let segments: [Segment]
    /// Where the first SOS marker is: what lies from here on is copied as it is.
    let scanStart: Int

    init(_ bytes: [UInt8]) throws(Failure) {
        guard bytes.count >= 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { throw .notJPEG }
        var found: [Segment] = []
        var offset = 2
        while true {
            guard offset + 1 < bytes.count, bytes[offset] == 0xFF else { throw .notJPEG }
            let marker = bytes[offset + 1]
            if marker == 0xFF {
                offset += 1
                continue
            }
            if marker == 0xDA { break }
            guard marker != 0xD9, marker != 0xD8, !(0xD0...0xD7).contains(marker), marker != 0x01,
                  offset + 4 <= bytes.count else { throw .notJPEG }
            let length = Int(bytes[offset + 2]) << 8 | Int(bytes[offset + 3])
            guard length >= 2, offset + 2 + length <= bytes.count else { throw .notJPEG }
            found.append(Segment(marker: marker, range: offset..<(offset + 2 + length)))
            offset += 2 + length
        }
        self.bytes = bytes
        segments = found
        scanStart = offset
    }

    func payload(_ segment: Segment) -> ArraySlice<UInt8> {
        bytes[segment.payload]
    }

    var exifSegment: Segment? {
        segments.first { $0.marker == 0xE1 && payload($0).starts(with: Self.exifHeader) }
    }

    var xmpSegment: Segment? {
        segments.first { $0.marker == 0xE1 && payload($0).starts(with: Self.xmpHeader) }
    }

    var photoshopSegment: Segment? {
        segments.first { $0.marker == 0xED && payload($0).starts(with: PhotoshopResources.header) }
    }

    var mpfSegment: Segment? {
        segments.first { $0.marker == 0xE2 && payload($0).starts(with: Self.mpfHeader) }
    }

    /// The copies the head holds.
    var copies: PhotoMetadataCopies {
        PhotoMetadataCopies(
            exif: exifSegment.map { Array(payload($0).dropFirst(Self.exifHeader.count)) },
            xmp: xmpSegment.map { Data(payload($0).dropFirst(Self.xmpHeader.count)) },
            iptc: photoshopResources?.data(PhotoshopResources.ResourceID.iptc)
        )
    }

    var photoshopResources: PhotoshopResources? {
        photoshopSegment.flatMap { PhotoshopResources(payload: Array(payload($0))) }
    }
}

/// Writing a JPEG's new metadata copies into a new file's bytes (PLAN.md §M46 ▸ Slice 5).
enum JPEGMetadataWrite {
    enum Refusal: Error, Equatable {
        /// A segment would pass the 64 KiB a JPEG segment can hold: the EXIF block, the XMP packet with
        /// no room left in it, or the IPTC records.
        case segmentTooLarge
    }

    /// The most a segment's payload may hold: its length counts itself.
    static let payloadLimit = 65533

    /// The file `file` with `copies` in place of the ones it holds. A copy equal to the old one leaves
    /// its segment as it was.
    static func rewrite(_ file: JPEGMetadataFile, with copies: PhotoMetadataCopies) throws(Refusal) -> [
        UInt8
    ] {
        let old = file.copies
        var plan = HeadPlan(file)
        if let exif = copies.exif, exif != old.exif {
            let payload = JPEGMetadataFile.exifHeader + exif
            guard payload.count <= payloadLimit else { throw .segmentTooLarge }
            plan.place(payload, marker: 0xE1, replacing: file.exifSegment, afterEXIF: false)
        }
        if let xmp = copies.xmp, xmp != old.xmp {
            guard let packet = fitted(xmp, room: payloadLimit - JPEGMetadataFile.xmpHeader.count) else {
                throw .segmentTooLarge
            }
            plan.place(
                JPEGMetadataFile.xmpHeader + [UInt8](packet),
                marker: 0xE1,
                replacing: file.xmpSegment,
                afterEXIF: true
            )
        }
        if let iptc = copies.iptc, iptc != old.iptc, let segment = file.photoshopSegment,
           var resources = file.photoshopResources {
            let digest = PhotoshopResources.ResourceID.iptcDigest
            let wasInStep = old.iptc.map(IPTCRecords.digest) == resources.data(digest)
            resources.setData(iptc, for: PhotoshopResources.ResourceID.iptc)
            // A digest that matched still matches; one that did not keeps saying so, as ImageIO reads
            // the records first while it does.
            if wasInStep { resources.setData(IPTCRecords.digest(iptc), for: digest) }
            let payload = resources.payload
            guard payload.count <= payloadLimit else { throw .segmentTooLarge }
            plan.place(payload, marker: 0xED, replacing: segment, afterEXIF: false)
        }
        var (head, mpfAt) = plan.head()
        if let mpfAt, let old = file.mpfSegment {
            adjustMultiPicture(&head, at: mpfAt, from: file, segment: old)
        }
        return head + file.bytes[file.scanStart...]
    }

    /// The segments of the new head: each one copied as it was, or written with a new payload.
    private struct HeadPlan {
        let file: JPEGMetadataFile
        var entries: [PlannedSegment]

        init(_ file: JPEGMetadataFile) {
            self.file = file
            entries = file.segments.map { PlannedSegment(
                marker: $0.marker,
                payload: nil,
                original: $0
            ) }
        }

        /// Puts `payload` in place of `segment`, or where there is none, after the leading APP0 segments,
        /// or after the EXIF segment where `afterEXIF` and there is one.
        mutating func place(
            _ payload: [UInt8],
            marker: UInt8,
            replacing segment: JPEGMetadataFile.Segment?,
            afterEXIF: Bool
        ) {
            if let segment, let index = entries.firstIndex(where: { $0.original == segment }) {
                entries[index].payload = payload
                return
            }
            var index = entries.prefix { $0.marker == 0xE0 }.count
            if afterEXIF, let exif = entries.firstIndex(where: isEXIF) {
                index = exif + 1
            }
            entries.insert(
                PlannedSegment(marker: marker, payload: payload, original: nil),
                at: index
            )
        }

        private func isEXIF(_ entry: PlannedSegment) -> Bool {
            guard entry.marker == 0xE1 else { return false }
            if let payload = entry.payload { return payload.starts(with: JPEGMetadataFile.exifHeader) }
            return entry.original.map { file.payload($0).starts(with: JPEGMetadataFile.exifHeader) } ?? false
        }

        /// The head from SOI to the scan, and where the multi-picture index's segment is in it.
        func head() -> (bytes: [UInt8], mpfAt: Int?) {
            var head: [UInt8] = [0xFF, 0xD8]
            var mpfAt: Int?
            for entry in entries {
                if let payload = entry.payload {
                    let length = payload.count + 2
                    head += [0xFF, entry.marker, UInt8(length >> 8), UInt8(length & 0xFF)] + payload
                } else if let original = entry.original {
                    if original == file.mpfSegment { mpfAt = head.count }
                    head += file.bytes[original.range]
                }
            }
            return (head, mpfAt)
        }
    }

    /// The packet with as much of its padding taken out as it needs to fit `room`, or `nil` when the XMP
    /// alone does not.
    static func fitted(_ packet: Data, room: Int) -> Data? {
        guard packet.count > room else { return packet }
        let bytes = [UInt8](packet)
        let end = Array("<?xpacket end".utf8)
        guard let tail = (0...(bytes.count - end.count)).reversed().first(where: {
            bytes[$0..<($0 + end.count)].elementsEqual(end)
        }) else { return nil }
        var start = tail
        while start > 0, [0x20, 0x0A, 0x0D, 0x09].contains(bytes[start - 1]) {
            start -= 1
        }
        let excess = packet.count - room
        guard tail - start >= excess else { return nil }
        return Data(bytes[..<(tail - excess)] + bytes[tail...])
    }

    /// The multi-picture index after the head changed size (CIPA DC-007): the first picture's size
    /// grows or shrinks with the head, and every later picture, which lies past the scan, moves by as
    /// much as the stretch between the index and the scan did, its offset counting from the index.
    private static func adjustMultiPicture(
        _ head: inout [UInt8],
        at newStart: Int,
        from file: JPEGMetadataFile,
        segment: JPEGMetadataFile.Segment
    ) {
        let tiffStart = newStart + 4 + JPEGMetadataFile.mpfHeader.count
        let tiffEnd = newStart + segment.range.count
        guard tiffStart < tiffEnd, let block = try? EXIFBlock(Array(head[tiffStart..<tiffEnd])),
              let entry = block.entry(0xB002, in: .primary), let range = block.valueRange(of: entry)
        else { return }
        let oldTiffStart = segment.payload.lowerBound + JPEGMetadataFile.mpfHeader.count
        let growth = head.count - file.scanStart
        let shift = (head.count - tiffStart) - (file.scanStart - oldTiffStart)
        let order = block.order
        for index in 0..<(range.count / 16) {
            let at = tiffStart + range.lowerBound + 16 * index
            let size = Int(EXIFBlock.uint32(head, at: at + 4, order))
            let offset = Int(EXIFBlock.uint32(head, at: at + 8, order))
            if index == 0 {
                head.replaceSubrange(
                    (at + 4)..<(at + 8),
                    with: EXIFBlock.bytes(of: UInt32(clamping: size + growth), order)
                )
            } else if offset != 0 {
                head.replaceSubrange(
                    (at + 8)..<(at + 12),
                    with: EXIFBlock.bytes(of: UInt32(clamping: offset + shift), order)
                )
            }
        }
    }

    /// Whether `written` is `original` with `copies` in it and nothing else changed: every other segment
    /// in its order and byte for byte, everything from the scan on the same, the copies as asked, and each
    /// later picture of a multi-picture file found where its index says.
    static func readsAsWritten(
        _ written: JPEGMetadataFile,
        original: JPEGMetadataFile,
        copies: PhotoMetadataCopies
    ) -> Bool {
        func others(_ file: JPEGMetadataFile) -> [ArraySlice<UInt8>] {
            let skipped = [file.exifSegment, file.xmpSegment, file.photoshopSegment, file.mpfSegment]
            return file.segments.filter { !skipped.contains($0) }.map { file.bytes[$0.range] }
        }
        guard others(written) == others(original),
              written.bytes[written.scanStart...].elementsEqual(
                  original.bytes[original.scanStart...]
              ),
              written.copies == copies
        else { return false }
        if let resources = original.photoshopResources {
            // Every resource but the records and their digest as it was.
            let edited: Set<UInt16> = [
                PhotoshopResources.ResourceID.iptc,
                PhotoshopResources.ResourceID.iptcDigest
            ]
            guard let now = written.photoshopResources,
                  now.resources.filter({ !edited.contains($0.id) })
                  == resources.resources.filter({ !edited.contains($0.id) }),
                  now.trailing == resources.trailing
            else { return false }
        }
        return picturesFollow(written, original: original)
    }

    /// Whether every later picture a multi-picture index names holds, where the written index says, the
    /// bytes it held where the original's said, and the first picture's size grew with the head. Compared
    /// with the original rather than checked for an SOI, since a file can come with an index that already
    /// points elsewhere: one Ultra HDR photo here does (probed 2026-12-16).
    private static func picturesFollow(_ file: JPEGMetadataFile, original: JPEGMetadataFile) -> Bool {
        guard let new = pictures(in: file), let old = pictures(in: original) else {
            return file.mpfSegment == nil && original.mpfSegment == nil
        }
        guard new.count == old.count, let first = new.first, let oldFirst = old.first,
              first.size == oldFirst.size + (file.scanStart - original.scanStart)
        else { return false }
        return zip(new, old).dropFirst().allSatisfy { new, old in
            guard new.size == old.size else { return false }
            let count = min(new.size, 4096)
            guard let newBytes = slice(file.bytes, from: new.start, count: count),
                  let oldBytes = slice(original.bytes, from: old.start, count: count)
            else { return new.start >= file.bytes.count && old.start >= original.bytes.count }
            return newBytes == oldBytes
        }
    }

    /// Each picture a multi-picture index names: its size, and where in the file it starts.
    private static func pictures(in file: JPEGMetadataFile) -> [(size: Int, start: Int)]? {
        guard let segment = file.mpfSegment else { return nil }
        let tiffStart = segment.payload.lowerBound + JPEGMetadataFile.mpfHeader.count
        guard let block = try? EXIFBlock(Array(file.bytes[tiffStart..<segment.range.upperBound])),
              let entry = block.entry(0xB002, in: .primary), let range = block.valueRange(of: entry)
        else { return nil }
        let entries = Array(block.bytes[range])
        return (0..<(entries.count / 16)).map { index in
            let size = Int(EXIFBlock.uint32(entries, at: 16 * index + 4, block.order))
            let offset = Int(EXIFBlock.uint32(entries, at: 16 * index + 8, block.order))
            return (size, index == 0 ? 0 : tiffStart + offset)
        }
    }

    private static func slice(_ bytes: [UInt8], from start: Int, count: Int) -> ArraySlice<UInt8>? {
        guard start >= 0, start < bytes.count else { return nil }
        return bytes[start..<min(bytes.count, start + count)]
    }
}

/// A segment of a JPEG's new head: one copied as it was, or one written with a new payload.
private struct PlannedSegment {
    let marker: UInt8
    var payload: [UInt8]?
    let original: JPEGMetadataFile.Segment?
}
