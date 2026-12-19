import Foundation

@testable import DirnexCore

/// The files ``PhotoTestWriter`` makes: a JPEG of any segments, with an MPF index where it has a second
/// picture, and a HEIC of `ftyp`, `meta` and `mdat`.
extension PhotoTestWriter {
    // MARK: - JPEG

    struct JPEG {
        /// Each segment's marker and payload, in order, between SOI and the scan.
        var segments: [(UInt8, [UInt8])]
        /// A second picture after the first one's EOI, as an MPF photo has.
        var second: [UInt8]?

        static let scan: [UInt8] = [0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00]
            + Array(repeating: 0x3C, count: 64) + [0xFF, 0x00] + Array(repeating: 0x7E, count: 32) + [
                0xFF,
                0xD9
            ]

        func bytes() -> [UInt8] {
            var head: [UInt8] = [0xFF, 0xD8]
            for (marker, payload) in segments {
                head += [
                    0xFF,
                    marker,
                    UInt8((payload.count + 2) >> 8),
                    UInt8((payload.count + 2) & 0xFF)
                ] + payload
            }
            return head + Self.scan + (second ?? [])
        }

        /// The file with its MPF segment's index filled in: the first picture's size, and the second's
        /// offset from the index's TIFF header.
        func withMultiPictureIndex() -> [UInt8] {
            guard let second, let index = segments.firstIndex(where: {
                $0.0 == 0xE2 && $0.1.starts(with: JPEGMetadataFile.mpfHeader)
            }) else { return bytes() }
            let first = bytes().count - second.count
            var tiffStart = 2
            for segment in segments[..<index] {
                tiffStart += 4 + segment.1.count
            }
            tiffStart += 4 + JPEGMetadataFile.mpfHeader.count
            var copy = self
            copy.segments[index].1 = PhotoTestWriter.mpf(
                pictures: [(first, 0), (second.count, first - tiffStart)]
            )
            return copy.bytes()
        }
    }

    static func app0() -> (UInt8, [UInt8]) {
        (0xE0, Array("JFIF\0".utf8) + [1, 1, 0, 0, 1, 0, 1, 0, 0])
    }

    static func exif(_ tiff: [UInt8]) -> (UInt8, [UInt8]) {
        (0xE1, JPEGMetadataFile.exifHeader + tiff)
    }

    static func xmp(_ packet: String) -> (UInt8, [UInt8]) {
        (0xE1, JPEGMetadataFile.xmpHeader + Array(packet.utf8))
    }

    /// Photoshop's APP13 holding the records, a digest of `digest` (their own MD5 where `nil`), and a
    /// resource the edit must leave alone.
    static func photoshop(_ records: [UInt8], digest: [UInt8]? = nil) -> (UInt8, [UInt8]) {
        func resource(_ id: UInt16, _ data: [UInt8]) -> [UInt8] {
            Array("8BIM".utf8) + EXIFBlock.bytes(of: id, .bigEndian) + [0, 0]
                + EXIFBlock.bytes(of: UInt32(data.count), .bigEndian) + data + (
                    data.count.isMultiple(of: 2) ? [] : [0]
                )
        }
        let payload = PhotoshopResources.header + resource(0x03ED, Array(repeating: 0x11, count: 16))
            + resource(PhotoshopResources.ResourceID.iptc, records)
            + resource(
                PhotoshopResources.ResourceID.iptcDigest,
                digest ?? IPTCRecords.digest(records)
            )
        return (0xED, payload)
    }

    /// An MPF segment indexing `pictures`, each a size and an offset.
    static func mpf(pictures: [(size: Int, offset: Int)]) -> [UInt8] {
        let entries = pictures.enumerated().flatMap { index, picture -> [UInt8] in
            let attribute: UInt32 = index == 0 ? 0x0003_0000 : 0
            return EXIFBlock.bytes(of: attribute, .bigEndian) + EXIFBlock.bytes(
                of: UInt32(picture.size),
                .bigEndian
            )
                + EXIFBlock.bytes(of: UInt32(picture.offset), .bigEndian) + [0, 0, 0, 0]
        }
        let tiff = TIFF(primary: [
            (0xB000, .undefined(Array("0100".utf8))), (0xB001, .long(UInt32(pictures.count))),
            (0xB002, .undefined(entries))
        ])
        return JPEGMetadataFile.mpfHeader + tiff.bytes()
    }

    /// IPTC records of record 2, each a number and its text, in Latin-1 unless `utf8`.
    static func records(_ sets: [(UInt8, String)], utf8: Bool = false) -> [UInt8] {
        let marker: [UInt8] = utf8 ? [0x1C, 1, 90, 0, 3] + IPTCRecords.utf8Escape : []
        return marker + [0x1C, 2, 0, 0, 2, 0, 4] + sets.flatMap { number, text in
            let value = utf8 ? Array(text.utf8) : Array(text.data(using: .isoLatin1) ?? Data())
            return [0x1C, 2, number, UInt8(value.count >> 8), UInt8(value.count & 0xFF)] + value
        }
    }

    static func packet(_ description: String, attributes: String = "") -> String {
        """
        <?xpacket begin="\u{FEFF}" id="W5M0MpCehiHzreSzNTczkc9d"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/"><rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">\
        <rdf:Description rdf:about="" xmlns:dc="http://purl.org/dc/elements/1.1/" \
        xmlns:xmp="http://ns.adobe.com/xap/1.0/" xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/" \
        xmlns:exif="http://ns.adobe.com/exif/1.0/" xmlns:vendor="http://example.com/vendor/1.0/" \(attributes)>\
        \(description)</rdf:Description></rdf:RDF></x:xmpmeta>
        \(String(repeating: " ", count: 300))
        <?xpacket end="w"?>
        """
    }

    // MARK: - HEIF

    /// A HEIC: a primary picture (item 1), a thumbnail (4) whose own XMP (5) describes it alone, and the
    /// primary's EXIF (2) and XMP (3) where given.
    struct HEIF {
        var exif: [UInt8]?
        var xmp: String?
        var ilocVersion: UInt8 = 1
        /// The EXIF item's bytes in `idat` rather than `mdat`.
        var exifInItemData = false
        var withMovie = false
        var picture: [UInt8] = Array(repeating: 0x9C, count: 300)
        var thumbnail: [UInt8] = Array(repeating: 0x4E, count: 60)
        var thumbnailXMP = Array("<x:xmpmeta xmlns:x=\"adobe:ns:meta/\"/>".utf8)

        var exifPayload: [UInt8]? {
            exif.map { [0, 0, 0, 6] + JPEGMetadataFile.exifHeader + $0 }
        }

        func bytes() -> [UInt8] {
            let first = layout(mdatStart: 0)
            return layout(mdatStart: first.count - mdatBody.count - 8)
        }

        private var payloads: [(id: UInt16, bytes: [UInt8])] {
            var list: [(UInt16, [UInt8])] = [(1, picture), (4, thumbnail), (5, thumbnailXMP)]
            if let payload = exifPayload, !exifInItemData { list.append((2, payload)) }
            if let xmp { list.append((3, Array(xmp.utf8))) }
            return list
        }

        private var mdatBody: [UInt8] {
            payloads.flatMap(\.bytes)
        }

        private var itemInfo: [UInt8] {
            var items = [
                HEIFItemInfo(id: 1, type: "hvc1"),
                HEIFItemInfo(id: 4, type: "hvc1"),
                HEIFItemInfo(id: 5, type: "mime", contentType: "application/rdf+xml")
            ]
            if exif != nil { items.append(HEIFItemInfo(id: 2, type: "Exif")) }
            if xmp != nil { items.append(
                HEIFItemInfo(id: 3, type: "mime", contentType: "application/rdf+xml")
            ) }
            let infos = items.flatMap { item in
                let hidden: UInt8 = item.type == "hvc1" ? 0 : 1
                return Self.box(
                    "infe",
                    [2, 0, 0, hidden] + EXIFBlock.bytes(of: item.id, .bigEndian) + [0, 0]
                        + Array(item.type.utf8) + [0] + (
                            item.contentType.map { Array($0.utf8) + [0] } ?? []
                        )
                )
            }
            return Self.box(
                "iinf",
                [0, 0, 0, 0] + EXIFBlock.bytes(of: UInt16(items.count), .bigEndian) + infos
            )
        }

        private func itemLocations(mdatStart: Int) -> [UInt8] {
            var locations: [HEIFItemLocation] = []
            var at = mdatStart + 8
            for (id, bytes) in payloads {
                locations.append(
                    HEIFItemLocation(id: id, method: 0, offset: at, length: bytes.count)
                )
                at += bytes.count
            }
            if exifInItemData, let payload = exifPayload {
                locations.append(
                    HEIFItemLocation(id: 2, method: 1, offset: 0, length: payload.count)
                )
            }
            var iloc: [UInt8] = [ilocVersion, 0, 0, 0, 0x44, 0x00] + EXIFBlock.bytes(
                of: UInt16(locations.count),
                .bigEndian
            )
            for location in locations.sorted(by: { $0.id < $1.id }) {
                iloc += EXIFBlock.bytes(of: location.id, .bigEndian)
                if ilocVersion == 1 { iloc += EXIFBlock.bytes(of: location.method, .bigEndian) }
                iloc += [0, 0] + [0, 1] + EXIFBlock.bytes(of: UInt32(location.offset), .bigEndian)
                    + EXIFBlock.bytes(of: UInt32(location.length), .bigEndian)
            }
            return Self.box("iloc", iloc)
        }

        private var references: [UInt8] {
            func reference(_ type: String, _ from: UInt16, _ to: UInt16) -> [UInt8] {
                Self.box(
                    type,
                    EXIFBlock.bytes(of: from, .bigEndian) + [0, 1] + EXIFBlock.bytes(
                        of: to,
                        .bigEndian
                    )
                )
            }
            var references = reference("thmb", 4, 1) + reference("cdsc", 5, 4)
            if exif != nil { references += reference("cdsc", 2, 1) }
            if xmp != nil { references += reference("cdsc", 3, 1) }
            return Self.box("iref", [0, 0, 0, 0] + references)
        }

        private func layout(mdatStart: Int) -> [UInt8] {
            let ftyp = Self.box("ftyp", Array("heic".utf8) + [0, 0, 0, 0] + Array("mif1heic".utf8))
            let handler = Self.box(
                "hdlr",
                [0, 0, 0, 0, 0, 0, 0, 0] + Array("pict".utf8) + Array(repeating: 0, count: 13)
            )
            let properties = Self.box(
                "iprp",
                Self.box("ipco", Self.box("ispe", [0, 0, 0, 0, 0, 0, 0, 64, 0, 0, 0, 48]))
            )
            var children = handler + Self.box("pitm", [0, 0, 0, 0, 0, 1]) + itemLocations(
                mdatStart: mdatStart
            )
                + itemInfo + references + properties
            if exifInItemData, let payload = exifPayload { children += Self.box("idat", payload) }
            let meta = Self.box("meta", [0, 0, 0, 0] + children)
            let movie = withMovie ? Self.box(
                "moov",
                Self.box("mvhd", Array(repeating: 0, count: 100))
            ) : []
            return ftyp + meta + movie + Self.box("mdat", mdatBody)
        }

        static func box(_ type: String, _ body: [UInt8]) -> [UInt8] {
            EXIFBlock.bytes(of: UInt32(body.count + 8), .bigEndian) + Array(type.utf8) + body
        }
    }
}

private struct HEIFItemInfo {
    let id: UInt16
    let type: String
    var contentType: String?
}

private struct HEIFItemLocation {
    let id: UInt16
    let method: UInt16
    let offset: Int
    let length: Int
}
