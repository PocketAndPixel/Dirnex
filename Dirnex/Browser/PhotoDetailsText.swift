import DirnexCore
import Foundation

/// The words Get Info's Image tab says a photo in (PLAN.md §M46 ▸ Slice 3): the core reads ImageIO's
/// answer into numbers, and this lays them out as rows in the user's language.
///
/// Units come from Foundation where it has them (millimetres, metres or feet), and the rest are the
/// notation a photographer reads in every language: "1/60 s", "f/2.8", "ISO 400", "+0.7 EV". A title, a
/// caption, a camera's name and a profile's are the file's own and stay as they are.
enum PhotoDetailsText {
    typealias Field = SoundDetailsText.Field

    /// The rows in groups, each group under a line: what a person wrote, when and where, the camera,
    /// and the picture. A group the file says nothing for is left out.
    static func sections(_ details: PhotoDetails) -> [[Field]] {
        [words(details), placeAndTime(details), camera(details), picture(details)].filter { !$0.isEmpty }
    }

    /// Title, caption, keywords, rating, creator and copyright: what a person may edit (Slice 5).
    static func words(_ details: PhotoDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, titleLabel, details.title)
        add(&fields, captionLabel, details.caption)
        add(
            &fields,
            keywordsLabel,
            details.keywords.isEmpty ? nil : details.keywords.joined(separator: ", ")
        )
        add(&fields, ratingLabel, details.rating.map(rating))
        add(
            &fields,
            creatorLabel,
            details.creators.isEmpty ? nil : details.creators.joined(separator: ", ")
        )
        add(&fields, copyrightLabel, details.copyright)
        return fields
    }

    /// When it was taken, and where.
    static func placeAndTime(_ details: PhotoDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, takenLabel, details.dateTaken.map(date))
        if let location = details.location {
            add(&fields, placeLabel, place(location))
            add(&fields, String(
                localized: "Altitude:",
                comment: "Get Info's Image tab: the height above the sea where the photo was taken."
            ), location.altitude.map(altitude))
        }
        return fields
    }

    /// The camera, the lens and the exposure.
    static func camera(_ details: PhotoDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, String(
            localized: "Camera:",
            comment: "Get Info's Image tab: the camera or phone that took the photo, \"NIKON D5500\"."
        ), details.camera)
        add(&fields, String(
            localized: "Lens:",
            comment: "Get Info's Image tab: the lens the photo was taken with."
        ), details.lens)
        add(&fields, String(
            localized: "Exposure:",
            comment: "Get Info's Image tab: the shutter speed, aperture, ISO and exposure bias."
        ), exposure(details))
        add(&fields, String(
            localized: "Focal length:",
            comment: "Get Info's Image tab: the lens's focal length, \"4.28 mm (26 mm on 35 mm film)\"."
        ), details.focalLength.map { focalLength($0, equivalent: details.focalLengthIn35mmFilm) })
        add(&fields, String(
            localized: "Flash:",
            comment: "Get Info's Image tab: whether the flash fired."
        ), details.flashFired.map(flash))
        return fields
    }

    /// The picture's size, its colour, how many there are, and the program that wrote the file.
    static func picture(_ details: PhotoDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, String(
            localized: "Dimensions:",
            comment: "Get Info's Image tab: the picture's width and height in pixels, as it is shown."
        ), dimensions(details))
        add(&fields, String(
            localized: "Color:",
            comment: "Get Info's Image tab: the picture's colour model, depth and profile."
        ), color(details))
        if details.imageCount > 1 {
            let label = details.isAnimated
                ? String(
                    localized: "Frames:",
                    comment: "Get Info's Image tab: how many frames an animation (a GIF) has."
                )
                : String(
                    localized: "Images:",
                    comment: "Get Info's Image tab: how many pictures a file holds, a TIFF's pages or an icon's sizes."
                )
            add(&fields, label, "\(details.imageCount)")
        }
        add(&fields, String(
            localized: "Application:",
            comment: "Get Info's Video, Audio, Image and PDF tabs: the program that wrote the file."
        ), details.software)
        return fields
    }
}

/// The values, each in the words of the user's language.
extension PhotoDetailsText {
    /// "4032 × 3024 · 12.2 MP", turned as the picture is shown; the megapixels from one on.
    static func dimensions(_ details: PhotoDetails) -> String? {
        guard let size = details.displayedSize else { return nil }
        let pixels = Double(size.width) * Double(size.height)
        guard pixels >= 1_000_000 else { return "\(size.width) × \(size.height)" }
        let megapixels = (pixels / 1_000_000).formatted(.number.precision(.fractionLength(1)))
        let amount = String(
            localized: "\(megapixels) MP",
            comment: "Get Info's Image tab: a picture's size in megapixels; %@ is the number, \"12.2\"."
        )
        return "\(size.width) × \(size.height) · \(amount)"
    }

    /// "RGB · 8-bit · Display P3 · HDR", leaving out what the file does not say.
    static func color(_ details: PhotoDetails) -> String? {
        var parts: [String] = []
        switch details.colorModel {
        case .gray?:
            parts.append(String(
                localized: "Grayscale",
                comment: "Get Info's Image tab: a picture in shades of grey, its colour model."
            ))
        // The models' own names, the same in every language.
        case let model?: parts.append(model.rawValue)
        case nil: break
        }
        if let depth = details.bitDepth { parts.append(FilmDetailsText.bitDepth(depth)) }
        if let profile = details.profileName { parts.append(profile) }
        if details.hasAlpha {
            parts.append(String(
                localized: "Alpha channel",
                comment: "Get Info's Image tab: the picture has transparency (an alpha channel)."
            ))
        }
        if details.hasGainMap { parts.append("HDR") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "1/60 s · f/2.8 · ISO 400 · +0.7 EV", leaving out what the camera did not record and a bias of
    /// none.
    static func exposure(_ details: PhotoDetails) -> String? {
        var parts: [String] = []
        if let time = details.exposureTime { parts.append(exposureTime(time)) }
        if let number = details.fNumber {
            parts.append("f/" + number.formatted(.number.precision(.fractionLength(0...1))))
        }
        if let iso = details.iso { parts.append("ISO \(iso)") }
        if let bias = details.exposureBias, bias.rounded(toPlaces: 1) != 0 {
            let stops = bias.formatted(
                .number.precision(.fractionLength(0...1)).sign(strategy: .always())
            )
            parts.append("\(stops) EV")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "1/60 s" up to a quarter of a second, and "0.5 s", "2 s", "30 s" above it, as exiftool and the
    /// cameras' own screens write it.
    static func exposureTime(_ seconds: Double) -> String {
        let amount = seconds <= 0.25
            ? "1/\(Int((1 / seconds).rounded()))"
            : seconds.formatted(.number.precision(.fractionLength(0...1)))
        return String(
            localized: "\(amount) s",
            comment: "Get Info's Image tab: a shutter speed in seconds; %@ is \"1/60\" or \"2.5\"."
        )
    }

    /// "4.28 mm (26 mm on 35 mm film)", or "18 mm" where the camera gives no equivalent.
    static func focalLength(_ millimetres: Double, equivalent: Int?) -> String {
        let own = Self.millimetres(millimetres)
        guard let equivalent else { return own }
        let film = Self.millimetres(Double(equivalent))
        return String(
            localized: "\(own) (\(film) on 35 mm film)",
            comment: "Get Info's Image tab: a focal length, then what it equals on 35 mm film: \"4.28 mm\", \"26 mm\"."
        )
    }

    /// "Fired" or "Did not fire".
    static func flash(_ fired: Bool) -> String {
        fired
            ? String(
                localized: "Fired",
                comment: "Get Info's Image tab: the flash fired for the photo."
            )
            : String(
                localized: "Did not fire",
                comment: "Get Info's Image tab: the camera has a flash and it did not fire for the photo."
            )
    }

    /// "★★★★☆", or the word for a photo rejected.
    static func rating(_ stars: Int) -> String {
        guard stars > 0 else { return rejectedWord }
        let filled = min(stars, 5)
        return String(repeating: "★", count: filled) + String(repeating: "☆", count: 5 - filled)
    }

    /// The date and time as the camera's clock read them, with the offset where the file gives one:
    /// "15 Sep 2026 at 12:54:44 GMT+3". A clock with no offset is written as it is, in no zone.
    static func date(_ taken: PhotoDate) -> String {
        var style = Date.FormatStyle(
            date: .abbreviated,
            time: taken.hour == nil ? .omitted : .standard,
            timeZone: taken.timeZone
        )
        if taken.utcOffset != nil, taken.hour != nil {
            style = style.timeZone(.localizedGMT(.short))
        }
        return taken.date.formatted(style)
    }

    /// "48°51′29.6″ N, 2°17′40.2″ E", each hemisphere in the user's language.
    static func place(_ location: PhotoLocation) -> String {
        let latitude = PhotoLocation.Sexagesimal(location.latitude)
        let longitude = PhotoLocation.Sexagesimal(location.longitude)
        let north = sexagesimal(latitude)
        let east = sexagesimal(longitude)
        let along = latitude.isNegative
            ? String(
                localized: "\(north) S",
                comment: "Get Info's Image tab: a latitude south of the equator; %@ is \"33°51′24.5″\"."
            )
            : String(
                localized: "\(north) N",
                comment: "Get Info's Image tab: a latitude north of the equator; %@ is \"48°51′29.6″\"."
            )
        let across = longitude.isNegative
            ? String(
                localized: "\(east) W",
                comment: "Get Info's Image tab: a longitude west of Greenwich; %@ is \"74°2′40.2″\"."
            )
            : String(
                localized: "\(east) E",
                comment: "Get Info's Image tab: a longitude east of Greenwich; %@ is \"2°17′40.2″\"."
            )
        return "\(along), \(across)"
    }

    /// "48°51′29.6″".
    static func sexagesimal(_ value: PhotoLocation.Sexagesimal) -> String {
        let seconds = value.seconds.formatted(.number.precision(.fractionLength(1)))
        return "\(value.degrees)°\(value.minutes)′\(seconds)″"
    }

    /// "139 m", or the feet a region that measures in feet reads.
    static func altitude(_ metres: Double) -> String {
        Measurement(value: metres, unit: UnitLength.meters).formatted(
            .measurement(
                width: .abbreviated,
                usage: .general,
                numberFormatStyle: .number.precision(.fractionLength(0))
            )
        )
    }

    /// The Maps app at the place, with a pin named `name`.
    static func mapsURL(_ location: PhotoLocation, name: String) -> URL? {
        // Six places is a tenth of a metre, finer than any camera's fix; EXIF's rationals read back
        // with fifteen (48.858222 comes back 48.858221666666665).
        let coordinate = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US_POSIX"))
            .precision(.fractionLength(0...6))
            .grouping(.never)
        var components = URLComponents()
        components.scheme = "maps"
        components.host = ""
        components.queryItems = [
            URLQueryItem(
                name: "ll",
                value: "\(location.latitude.formatted(coordinate)),\(location.longitude.formatted(coordinate))"
            ),
            URLQueryItem(name: "q", value: name)
        ]
        return components.url
    }
}

/// The captions the tab checks for, and the helpers the rows share.
extension PhotoDetailsText {
    static var titleLabel: String {
        String(
            localized: "Title:",
            comment: "Get Info's Video, Audio, Image and PDF tabs: the title the file gives itself."
        )
    }

    static var captionLabel: String {
        String(
            localized: "Caption:",
            comment: "Get Info's Image tab: the description written for the photo."
        )
    }

    static var keywordsLabel: String {
        String(
            localized: "Keywords:",
            comment: "Get Info's Image and PDF tabs: the words the file is tagged with, \"harbour, boats\"."
        )
    }

    static var ratingLabel: String {
        String(localized: "Rating:", comment: "Get Info's Image tab: the photo's rating, in stars.")
    }

    static var creatorLabel: String {
        String(localized: "Creator:", comment: "Get Info's Image tab: who took or made the photo.")
    }

    static var copyrightLabel: String {
        String(
            localized: "Copyright:",
            comment: "Get Info's Audio, Image and App tabs: the copyright notice the file or app carries."
        )
    }

    /// The rating of a photo marked as a reject, and the box that marks one.
    static var rejectedWord: String {
        String(
            localized: "Rejected",
            comment: "Get Info's Image tab: the photo's rating says it was rejected (marked as a reject)."
        )
    }

    static var takenLabel: String {
        String(localized: "Taken:", comment: "Get Info's Image tab: when the photo was taken.")
    }

    static var placeLabel: String {
        String(
            localized: "Place:",
            comment: "Get Info's Image tab: where the photo was taken, as latitude and longitude."
        )
    }

    private static func millimetres(_ value: Double) -> String {
        Measurement(value: value, unit: UnitLength.millimeters).formatted(
            .measurement(
                width: .abbreviated,
                usage: .asProvided,
                numberFormatStyle: .number.precision(.fractionLength(0...2))
            )
        )
    }

    fileprivate static func add(_ fields: inout [Field], _ label: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        fields.append(Field(label: label, value: value))
    }
}

private extension Double {
    func rounded(toPlaces places: Int) -> Double {
        let scale = pow(10, Double(places))
        return (self * scale).rounded() / scale
    }
}
