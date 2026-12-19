import Foundation

/// The XMP half of ``PhotoMetadataEdit`` (PLAN.md §M46 ▸ Slice 5): the packet's own fields, and every
/// other place in it that says the same thing.
extension PhotoMetadataEdit {
    /// The packet with the edit in it, or `nil` where XMP is left as it is: the edit changes only the
    /// date or the place, and the packet holds neither, or there is no packet and no new word to put in
    /// one.
    static func editXMP(
        _ packet: XMPPacket?,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes,
        oldDate: PhotoDate?
    ) -> Data? {
        let dates: [XMPPacket.Property] = [
            .dateCreated,
            .dateTimeOriginal,
            .createDate,
            .dateTimeDigitized,
            .offsetTimeOriginal,
            .offsetTimeDigitized
        ]
        let datesHeld = packet.map { packet in dates.contains(where: packet.contains) } ?? false
        let placeHeld = packet?.contains(namespace: XMPPacket.Namespace.exif, namePrefix: "GPS") ?? false
        guard changes.words || (changes.dateTaken && datesHeld) || (changes.location && placeHeld)
        else { return nil }
        guard packet != nil || changes.setsWords(edited) else { return nil }
        let packet = packet ?? .empty()
        if changes.title { packet.setDefaultLanguageText(edited.title, for: .title) }
        if changes.caption { packet.setDefaultLanguageText(edited.caption, for: .description) }
        if changes.copyright { packet.setDefaultLanguageText(edited.copyright, for: .rights) }
        if changes.keywords { packet.setList(edited.keywords, ordered: false, for: .subject) }
        if changes.creators { packet.setList(edited.creators, ordered: true, for: .creator) }
        if changes.rating { packet.setText(edited.rating.map(String.init), for: .rating) }
        editOtherNames(packet, edited: edited, changes: changes)
        if changes.dateTaken, datesHeld { editXMPDates(
            packet,
            date: edited.dateTaken,
            oldDate: oldDate
        ) }
        if changes.location, placeHeld { editXMPPlace(packet, location: edited.location) }
        return packet.serialized()
    }

    /// The names a field may stand under beside Dublin Core's, each written where the packet has it: the
    /// TIFF schema's, and the PDF schema's, as Canva writes the author of every picture it exports.
    /// ImageIO reads all of them where `dc` says nothing, so a creator cleared from `dc` alone came back
    /// (probed 2026-12-19).
    private static func editOtherNames(
        _ packet: XMPPacket,
        edited: PhotoMetadata,
        changes: PhotoMetadata.Changes
    ) {
        func held(_ namespace: String, _ prefix: String, _ name: String) -> XMPPacket.Property? {
            let property = XMPPacket.Property(namespace: namespace, prefix: prefix, name: name)
            return packet.contains(property) ? property : nil
        }
        func pdf(_ name: String) -> XMPPacket.Property? {
            held(XMPPacket.Namespace.pdf, "pdf", name)
        }
        func tiff(_ name: String) -> XMPPacket.Property? {
            held(XMPPacket.Namespace.tiff, "tiff", name)
        }
        if changes.title, let property = pdf("Title") { packet.setText(edited.title, for: property) }
        if changes.caption {
            if let property = pdf("Subject") { packet.setText(edited.caption, for: property) }
            if let property = tiff("ImageDescription") {
                packet.setDefaultLanguageText(edited.caption, for: property)
            }
        }
        if changes.creators {
            let creators = edited.creators.isEmpty ? nil : edited.creators.joined(separator: "; ")
            for property in [pdf("Author"), tiff("Artist")].compactMap(\.self) {
                packet.setText(creators, for: property)
            }
        }
        if changes.copyright, let property = tiff("Copyright") {
            packet.setDefaultLanguageText(edited.copyright, for: property)
        }
    }

    /// The date taken goes where the packet holds it (`photoshop:DateCreated`, `exif:DateTimeOriginal`),
    /// and the date it was made or digitized follows where it was the same. A date cleared takes all four
    /// away, or the one left would read as the date taken. The offsets beside them follow: ImageIO, which
    /// writes them, reads one left there as the new date's where EXIF has none (probed 2026-12-19).
    private static func editXMPDates(_ packet: XMPPacket, date: PhotoDate?, oldDate: PhotoDate?) {
        let text = date.map(xmpText)
        let offset = date?.utcOffset.map(PhotoEXIFEdit.offsetText)
        func set(_ text: String?, for property: XMPPacket.Property) {
            if packet.contains(property) { packet.setText(text, for: property) }
        }
        set(text, for: .dateCreated)
        set(text, for: .dateTimeOriginal)
        set(offset, for: .offsetTimeOriginal)
        let digitized = [XMPPacket.Property.createDate, .dateTimeDigitized].filter(packet.contains)
        let following = digitized.filter {
            date == nil || sameClock(packet.text($0).flatMap(xmpDate), oldDate)
        }
        for property in following {
            packet.setText(text, for: property)
        }
        if digitized.isEmpty || !following.isEmpty { set(offset, for: .offsetTimeDigitized) }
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
}
