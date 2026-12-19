@testable import DirnexCore

/// The TIFF files ``PhotoTestWriter`` makes (PLAN.md §M46 ▸ Slice 11): pages laid out as Photoshop's and
/// `tiffutil`'s are, each picture's strip before its directory.
extension PhotoTestWriter {
    struct Page {
        var primary: Entries = []
        var exif: Entries?
        var gps: Entries?
        /// A directory hanging under the page (`SubIFDs`), as a RAW's sensor data does.
        var under: Entries?
        var strip: [UInt8] = Array(repeating: 0x5A, count: 24)
        /// Takes its GPS directory from the first page, rather than having one of its own.
        var sharesFirstGPS = false
    }

    /// Where each part of a page lies in the file.
    private struct PageLayout {
        var strip = 0
        var primary = 0
        var exif = 0
        var gps = 0
        var under = 0
    }

    static func tiffFile(_ pages: [Page], order: EXIFBlock.ByteOrder = .bigEndian) -> [UInt8] {
        func entries(_ page: Page, _ at: PageLayout) -> Entries {
            var entries = page.primary + [
                (0x0100, .short(2)), (0x0101, .short(4)), (0x0106, .short(2)),
                (0x0111, .long(UInt32(at.strip))), (0x0117, .long(UInt32(page.strip.count)))
            ]
            if page.exif != nil { entries.append((EXIFBlock.PointerTag.exif, .long(UInt32(at.exif)))) }
            if page.gps != nil || page.sharesFirstGPS {
                entries.append((EXIFBlock.PointerTag.gps, .long(UInt32(at.gps))))
            }
            if page.under != nil { entries.append((0x014A, .long(UInt32(at.under)))) }
            return entries
        }
        var layouts: [PageLayout] = []
        var offset = 8
        for page in pages {
            var layout = PageLayout(strip: offset)
            offset += page.strip.count + page.strip.count % 2
            layout.primary = offset
            offset += TIFF.size(of: entries(page, layout), order)
            layout.exif = offset
            offset += page.exif.map { TIFF.size(of: $0, order) } ?? 0
            layout.gps = page.sharesFirstGPS ? layouts[0].gps : offset
            offset += page.gps.map { TIFF.size(of: $0, order) } ?? 0
            layout.under = offset
            offset += page.under.map { TIFF.size(of: $0, order) } ?? 0
            layouts.append(layout)
        }
        var bytes: [UInt8] = (order == .bigEndian ? [0x4D, 0x4D] : [0x49, 0x49])
            + EXIFBlock.bytes(of: UInt16(42), order)
            + EXIFBlock.bytes(of: UInt32(layouts[0].primary), order)
        for (index, page) in pages.enumerated() {
            let layout = layouts[index]
            bytes += page.strip + (page.strip.count.isMultiple(of: 2) ? [] : [0])
            let next = index + 1 < pages.count ? layouts[index + 1].primary : 0
            bytes += TIFF.directory(entries(page, layout), at: bytes.count, next: next, order)
            for under in [page.exif, page.gps, page.under].compactMap(\.self) {
                bytes += TIFF.directory(under, at: bytes.count, next: 0, order)
            }
        }
        return bytes
    }

    /// Photoshop's resources as a TIFF keeps them, without the name an APP13 opens with.
    static func photoshopValue(_ records: [UInt8], digest: [UInt8]? = nil) -> Value {
        .undefined(
            Array(photoshop(records, digest: digest).1.dropFirst(PhotoshopResources.header.count))
        )
    }
}
