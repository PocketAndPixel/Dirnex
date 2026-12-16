import Foundation

/// The places one picture keeps what a person writes about it (PLAN.md §M46 ▸ Slice 5), as a JPEG or a
/// HEIF holds them: EXIF's TIFF block, an XMP packet, and in a JPEG the IPTC records.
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
    /// which the edit's changes are taken.
    static func apply(
        _ edited: PhotoMetadata,
        original: PhotoDetails,
        to copies: PhotoMetadataCopies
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
            block, to: edited, changes: changes, orientation: original.orientation
        ) {
            result.exif = exif
        }

        let packet: XMPPacket?
        do {
            packet = try copies.xmp.map { data throws(XMPPacket.Failure) in try XMPPacket(data) }
        } catch {
            throw .damagedXMP
        }
        if let xmp = editXMP(packet, edited: edited, changes: changes, oldDate: original.dateTaken) {
            result.xmp = xmp
        }

        if let iptc = copies.iptc, changes.dateTaken || changes.words {
            guard var records = try? IPTCRecords(iptc) else { throw .damagedIPTC }
            editIPTC(&records, edited: edited, changes: changes)
            result.iptc = records.bytes
        }
        return result
    }

    // MARK: - XMP

    /// The packet with the edit in it, or `nil` where XMP is left as it is: the edit changes only the
    /// date or the place, and the packet holds neither, or there is no packet and nothing else changes.
    private static func editXMP(
        _ packet: XMPPacket?,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes,
        oldDate: PhotoDate?
    ) -> Data? {
        let dates: [XMPPacket.Property] = [
            .dateCreated,
            .dateTimeOriginal,
            .createDate,
            .dateTimeDigitized
        ]
        let datesHeld = packet.map { packet in dates.contains(where: packet.contains) } ?? false
        let placeHeld = packet?.contains(namespace: XMPPacket.Namespace.exif, namePrefix: "GPS") ?? false
        guard changes.words || (changes.dateTaken && datesHeld) || (changes.location && placeHeld)
        else { return nil }
        let packet = packet ?? .empty()
        if changes.title { packet.setDefaultLanguageText(edited.title, for: .title) }
        if changes.caption { packet.setDefaultLanguageText(edited.caption, for: .description) }
        if changes.copyright { packet.setDefaultLanguageText(edited.copyright, for: .rights) }
        if changes.keywords { packet.setList(edited.keywords, ordered: false, for: .subject) }
        if changes.creators { packet.setList(edited.creators, ordered: true, for: .creator) }
        if changes.rating { packet.setText(edited.rating.map(String.init), for: .rating) }
        if changes.dateTaken, datesHeld { editXMPDates(
            packet,
            date: edited.dateTaken,
            oldDate: oldDate
        ) }
        if changes.location, placeHeld { editXMPPlace(packet, location: edited.location) }
        return packet.serialized()
    }

    /// The date taken goes where the packet holds it (`photoshop:DateCreated`, `exif:DateTimeOriginal`),
    /// and the date it was made or digitized follows where it was the same. A date cleared takes all four
    /// away, or the one left would read as the date taken.
    private static func editXMPDates(_ packet: XMPPacket, date: PhotoDate?, oldDate: PhotoDate?) {
        let text = date.map(xmpText)
        for property in [XMPPacket.Property.dateCreated, .dateTimeOriginal] where packet.contains(
            property
        ) {
            packet.setText(text, for: property)
        }
        for property in [XMPPacket.Property.createDate, .dateTimeDigitized] where packet.contains(
            property
        ) {
            let held = packet.text(property).flatMap(xmpDate)
            if date == nil || sameClock(held, oldDate) { packet.setText(text, for: property) }
        }
    }

    /// A place goes where the packet holds one, replacing the whole old record as EXIF's is; a place
    /// cleared takes every `exif:GPS…` property away.
    private static func editXMPPlace(_ packet: XMPPacket, location: PhotoLocation?) {
        packet.removeAll(namespace: XMPPacket.Namespace.exif, namePrefix: "GPS")
        guard let location else { return }
        packet.setText("2.3.0.0", for: .gpsVersionID)
        packet.setText(
            xmpCoordinate(location.latitude, positive: "N", negative: "S"),
            for: .gpsLatitude
        )
        packet.setText(
            xmpCoordinate(location.longitude, positive: "E", negative: "W"),
            for: .gpsLongitude
        )
        if let altitude = location.altitude {
            packet.setText("\(Int((abs(altitude) * 100).rounded()))/100", for: .gpsAltitude)
            packet.setText(altitude < 0 ? "1" : "0", for: .gpsAltitudeRef)
        }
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
    private static func sameClock(_ one: PhotoDate?, _ two: PhotoDate?) -> Bool {
        guard let one, let two else { return false }
        let offsets = one.utcOffset == nil || two.utcOffset == nil || one.utcOffset == two.utcOffset
        return offsets && one.year == two.year && one.month == two.month && one.day == two.day
            && (one.hour ?? 0) == (two.hour ?? 0) && (one.minute ?? 0) == (two.minute ?? 0)
            && (one.second ?? 0) == (two.second ?? 0)
    }
}
