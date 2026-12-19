import Foundation

/// The places one picture keeps what a person writes about it (PLAN.md §M46 ▸ Slice 5), as a JPEG or a
/// HEIF holds them: EXIF's TIFF block, an XMP packet, and in a JPEG the IPTC records. A PNG holds the
/// first two, with its text beside them (``PNGMetadataFile``), and each page of a TIFF its own
/// (``TIFFMetadataFile``).
struct PhotoMetadataCopies: Equatable, Sendable {
    /// The TIFF block, from its byte order on.
    var exif: [UInt8]?
    var xmp: Data?
    /// IPTC's data sets, as Photoshop's 0x0404 resource holds them.
    var iptc: [UInt8]?
}

/// Writing an edit into every copy a picture holds of each field (PLAN.md §M46 ▸ Slice 5).
///
/// ImageIO reconciles the copies as the MWG guidelines have it (probed 2026-12-16): EXIF's caption,
/// creator, copyright and date win over XMP's, XMP's over IPTC's, and IPTC's over all of them where
/// its digest no longer matches. So each field goes into every copy the file has of it, and the date
/// and the place, which ImageIO reads from EXIF first, into EXIF always. XMP takes every field a
/// person writes. IPTC is written only where the file has it.
enum PhotoMetadataEdit {
    enum Refusal: Error, Equatable {
        /// The EXIF block does not read, and the edit has to change it.
        case damagedEXIF
        /// The XMP packet does not read, and the edit has to change it.
        case damagedXMP
        /// The IPTC records do not read, and the edit has to change them.
        case damagedIPTC
    }

    /// The copies with `edited` written into them. `original` is ImageIO's reading of the picture, from
    /// which the edit's changes are taken. `addsArtist` is ``PhotoEXIFEdit``'s.
    static func apply(
        _ edited: PhotoMetadata,
        original: PhotoDetails,
        to copies: PhotoMetadataCopies,
        addsArtist: Bool = false
    ) throws(Refusal) -> PhotoMetadataCopies {
        let changes = PhotoMetadata.Changes(from: PhotoMetadata(original), to: edited)
        let edited = edited.normalized
        guard !changes.isEmpty else { return copies }
        var result = copies

        let block: EXIFBlock?
        do {
            block = try copies.exif.map { bytes throws(EXIFBlock.Failure) in try EXIFBlock(bytes) }
        } catch {
            if changes.dateTaken || changes.location || changes.caption || changes.creators
                || changes.copyright { throw .damagedEXIF }
            block = nil
        }
        if block != nil || copies.exif == nil, let exif = PhotoEXIFEdit.edit(
            block, to: edited, changes: changes, orientation: original.orientation,
            addsArtist: addsArtist
        ) {
            result.exif = exif
        }

        if let xmp = try xmp(
            copies.xmp,
            edited: edited,
            changes: changes,
            oldDate: original.dateTaken
        ) {
            result.xmp = xmp
        }
        if let iptc = copies.iptc, changes.dateTaken || changes.words {
            result.iptc = try Self.iptc(iptc, edited: edited, changes: changes)
        }
        return result
    }

    /// The XMP packet `data` with the edit in it, or `nil` where XMP is left as it is (`editXMP`).
    static func xmp(
        _ data: Data?,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes,
        oldDate: PhotoDate?
    ) throws(Refusal) -> Data? {
        let packet: XMPPacket?
        do {
            packet = try data.map { data throws(XMPPacket.Failure) in try XMPPacket(data) }
        } catch {
            throw .damagedXMP
        }
        return editXMP(packet, edited: edited.normalized, changes: changes, oldDate: oldDate)
    }

    /// The IPTC records with the edit in them.
    static func iptc(
        _ bytes: [UInt8],
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes
    ) throws(Refusal) -> [UInt8] {
        guard var records = try? IPTCRecords(bytes) else { throw .damagedIPTC }
        editIPTC(&records, edited: edited.normalized, changes: changes)
        return records.bytes
    }

    // MARK: - IPTC

    /// The fields the records hold, where the edit changes them. The date and time go where the records
    /// have them, and the digital creation date follows where it was the same.
    private static func editIPTC(
        _ records: inout IPTCRecords,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes
    ) {
        typealias Number = IPTCRecords.Number
        if changes.title { records.set(edited.title.map { [$0] } ?? [], number: Number.title) }
        if changes.caption { records.set(edited.caption.map { [$0] } ?? [], number: Number.caption) }
        if changes.copyright { records.set(
            edited.copyright.map { [$0] } ?? [],
            number: Number.copyright
        ) }
        if changes.keywords { records.set(edited.keywords, number: Number.keyword) }
        if changes.creators { records.set(edited.creators, number: Number.byline) }
        guard changes.dateTaken else { return }
        guard let date = edited.dateTaken else {
            // ImageIO reads the digital creation date as the date digitized, which reads as the date
            // taken where there is no other, so a date cleared takes all four away.
            for number in [
                Number.dateCreated,
                Number.timeCreated,
                Number.digitalCreationDate,
                Number.digitalCreationTime
            ] {
                records.set([], number: number)
            }
            return
        }
        guard records.contains(Number.dateCreated) || records.contains(Number.timeCreated) else { return }
        let follows = records.contains(Number.digitalCreationDate)
            && records.texts(Number.digitalCreationDate) == records.texts(Number.dateCreated)
            && records.texts(Number.digitalCreationTime) == records.texts(Number.timeCreated)
        records.set([iptcDate(date)], number: Number.dateCreated)
        records.set([iptcTime(date)], number: Number.timeCreated)
        if follows {
            records.set([iptcDate(date)], number: Number.digitalCreationDate)
            records.set([iptcTime(date)], number: Number.digitalCreationTime)
        }
    }

    // MARK: - Words for dates and places

    /// "2026-09-15T12:54:44+03:00", or without the offset where the date has none.
    static func xmpText(_ date: PhotoDate) -> String {
        let digits = PhotoEXIFEdit.digits
        return "\(digits(date.year, 4))-\(digits(date.month, 2))-\(digits(date.day, 2))"
            + "T\(digits(date.hour ?? 0, 2)):\(digits(date.minute ?? 0, 2)):\(digits(date.second ?? 0, 2))"
            + (date.utcOffset.map(PhotoEXIFEdit.offsetText) ?? "")
    }

    /// An XMP date: "2026-09-15", "2026-09-15T12:54", "2026-09-15T12:54:44.123+03:00".
    static func xmpDate(_ text: String) -> PhotoDate? {
        let parts = text.split(separator: "T", maxSplits: 1)
        let day = parts.first?.split(separator: "-").compactMap { Int($0) } ?? []
        guard day.count == 3 else { return nil }
        guard parts.count == 2 else { return PhotoDate(year: day[0], month: day[1], day: day[2]) }
        var clock = String(parts[1])
        var offset: Int?
        if clock.hasSuffix("Z") {
            offset = 0
            clock.removeLast()
        } else if let sign = clock.lastIndex(where: { $0 == "+" || $0 == "-" }) {
            offset = PhotoDate.offset(String(clock[sign...]))
            clock = String(clock[..<sign])
        }
        let fields = clock.split(separator: ":").map { $0.split(separator: ".").first.map(
            String.init
        ) ?? "" }
        let numbers = fields.compactMap { Int($0) }
        guard numbers.count >= 2, numbers.count == fields.count else { return nil }
        return PhotoDate(
            year: day[0], month: day[1], day: day[2],
            hour: numbers[0], minute: numbers[1], second: numbers.count > 2 ? numbers[2] : 0,
            utcOffset: offset
        )
    }

    /// IPTC's "CCYYMMDD".
    static func iptcDate(_ date: PhotoDate) -> String {
        PhotoEXIFEdit.digits(date.year, 4) + PhotoEXIFEdit.digits(date.month, 2) + PhotoEXIFEdit.digits(
            date.day,
            2
        )
    }

    /// IPTC's "HHMMSS±HHMM", without the offset where the date has none rather than with one invented.
    static func iptcTime(_ date: PhotoDate) -> String {
        let digits = PhotoEXIFEdit.digits
        let clock = digits(date.hour ?? 0, 2) + digits(date.minute ?? 0, 2) + digits(
            date.second ?? 0,
            2
        )
        return clock + (
            date.utcOffset.map { PhotoEXIFEdit.offsetText($0).replacingOccurrences(of: ":", with: "") } ?? ""
        )
    }

    /// XMP's "48,51.493320N": degrees, then minutes to a millionth, about 2 mm.
    static func xmpCoordinate(_ value: Double, positive: String, negative: String) -> String {
        let micro = Int((abs(value) * 60 * 1_000_000).rounded())
        let degrees = micro / 60_000_000
        let minutes = micro % 60_000_000
        let whole = minutes / 1_000_000
        let fraction = PhotoEXIFEdit.digits(minutes % 1_000_000, 6)
        return "\(degrees),\(whole).\(fraction)" + (value < 0 ? negative : positive)
    }

    /// Whether two dates read the same clock, a missing offset matching any.
    static func sameClock(_ one: PhotoDate?, _ two: PhotoDate?) -> Bool {
        guard let one, let two else { return false }
        let offsets = one.utcOffset == nil || two.utcOffset == nil || one.utcOffset == two.utcOffset
        return offsets && one.year == two.year && one.month == two.month && one.day == two.day
            && (one.hour ?? 0) == (two.hour ?? 0) && (one.minute ?? 0) == (two.minute ?? 0)
            && (one.second ?? 0) == (two.second ?? 0)
    }
}
