import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Get Info's Image tab (PLAN.md §M46 ▸ Slice 3): the names the core reads ImageIO's answer by, the
/// words a photo's details are said in, and the tab over pictures ImageIO itself wrote.
///
/// The app test target inherits the developer's language pin (docs/NOTES.md ▸ Localization), so the
/// claims about English words are guarded by `readsEnglish`, and every other claim holds in any
/// language.
@Suite("Get Info ▸ the Image tab")
@MainActor
struct PhotoDetailsTextTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    /// The region's decimal separator, which the language does not set: an English app on a European
    /// region writes "0,5 s".
    private var point: String { Locale.current.decimalSeparator ?? "." }

    // MARK: - ImageIO's names

    @Test("every name the core reads ImageIO's answer by is ImageIO's own constant")
    func keysAreImageIOs() {
        let pairs: [(String, CFString)] = [
            (ImageIOKey.pixelWidth, kCGImagePropertyPixelWidth),
            (ImageIOKey.pixelHeight, kCGImagePropertyPixelHeight),
            (ImageIOKey.orientation, kCGImagePropertyOrientation),
            (ImageIOKey.orientation, kCGImagePropertyTIFFOrientation),
            (ImageIOKey.colorModel, kCGImagePropertyColorModel),
            (ImageIOKey.depth, kCGImagePropertyDepth),
            (ImageIOKey.profileName, kCGImagePropertyProfileName),
            (ImageIOKey.hasAlpha, kCGImagePropertyHasAlpha),
            (ImageIOKey.tiff, kCGImagePropertyTIFFDictionary),
            (ImageIOKey.exif, kCGImagePropertyExifDictionary),
            (ImageIOKey.exifAux, kCGImagePropertyExifAuxDictionary),
            (ImageIOKey.gps, kCGImagePropertyGPSDictionary),
            (ImageIOKey.iptc, kCGImagePropertyIPTCDictionary),
            (ImageIOKey.png, kCGImagePropertyPNGDictionary),
            (ImageIOKey.gif, kCGImagePropertyGIFDictionary),
            (ImageIOKey.webP, kCGImagePropertyWebPDictionary),
            (ImageIOKey.heics, kCGImagePropertyHEICSDictionary),
            (ImageIOKey.dng, kCGImagePropertyDNGDictionary),
            (ImageIOKey.defaultCropSize, kCGImagePropertyDNGDefaultCropSize),
            (ImageIOKey.make, kCGImagePropertyTIFFMake),
            (ImageIOKey.model, kCGImagePropertyTIFFModel),
            (ImageIOKey.software, kCGImagePropertyTIFFSoftware),
            (ImageIOKey.software, kCGImagePropertyPNGSoftware),
            (ImageIOKey.author, kCGImagePropertyPNGAuthor),
            (ImageIOKey.artist, kCGImagePropertyTIFFArtist),
            (ImageIOKey.copyright, kCGImagePropertyTIFFCopyright),
            (ImageIOKey.exposureTime, kCGImagePropertyExifExposureTime),
            (ImageIOKey.fNumber, kCGImagePropertyExifFNumber),
            (ImageIOKey.isoSpeedRatings, kCGImagePropertyExifISOSpeedRatings),
            (ImageIOKey.exposureBias, kCGImagePropertyExifExposureBiasValue),
            (ImageIOKey.focalLength, kCGImagePropertyExifFocalLength),
            (ImageIOKey.focalLengthIn35mmFilm, kCGImagePropertyExifFocalLenIn35mmFilm),
            (ImageIOKey.flash, kCGImagePropertyExifFlash),
            (ImageIOKey.lensModel, kCGImagePropertyExifLensModel),
            (ImageIOKey.lensModel, kCGImagePropertyExifAuxLensModel),
            (ImageIOKey.dateTimeOriginal, kCGImagePropertyExifDateTimeOriginal),
            (ImageIOKey.dateTimeDigitized, kCGImagePropertyExifDateTimeDigitized),
            (ImageIOKey.offsetTimeOriginal, kCGImagePropertyExifOffsetTimeOriginal),
            (ImageIOKey.offsetTimeDigitized, kCGImagePropertyExifOffsetTimeDigitized),
            (ImageIOKey.latitude, kCGImagePropertyGPSLatitude),
            (ImageIOKey.latitudeRef, kCGImagePropertyGPSLatitudeRef),
            (ImageIOKey.longitude, kCGImagePropertyGPSLongitude),
            (ImageIOKey.longitudeRef, kCGImagePropertyGPSLongitudeRef),
            (ImageIOKey.altitude, kCGImagePropertyGPSAltitude),
            (ImageIOKey.altitudeRef, kCGImagePropertyGPSAltitudeRef),
            (ImageIOKey.objectName, kCGImagePropertyIPTCObjectName),
            (ImageIOKey.captionAbstract, kCGImagePropertyIPTCCaptionAbstract),
            (ImageIOKey.keywords, kCGImagePropertyIPTCKeywords),
            (ImageIOKey.starRating, kCGImagePropertyIPTCStarRating),
            (ImageIOKey.byline, kCGImagePropertyIPTCByline),
            (ImageIOKey.copyrightNotice, kCGImagePropertyIPTCCopyrightNotice),
            (ImageIOKey.dateCreated, kCGImagePropertyIPTCDateCreated),
            (ImageIOKey.timeCreated, kCGImagePropertyIPTCTimeCreated),
            (ImageIOKey.delayTime, kCGImagePropertyGIFDelayTime),
            (ImageIOKey.delayTime, kCGImagePropertyAPNGDelayTime),
            (ImageIOKey.delayTime, kCGImagePropertyWebPDelayTime),
            (ImageIOKey.delayTime, kCGImagePropertyHEICSDelayTime),
            (ImageIOKey.fileContents, kCGImagePropertyFileContentsDictionary),
            (ImageIOKey.images, kCGImagePropertyImages),
            (ImageIOKey.imageIndex, kCGImagePropertyImageIndex),
            (ImageIOKey.auxiliaryData, kCGImagePropertyAuxiliaryData),
            (ImageIOKey.auxiliaryDataType, kCGImagePropertyAuxiliaryDataType),
            (ImageIOKey.hdrGainMap, kCGImageAuxiliaryDataTypeHDRGainMap)
        ]
        for (ours, theirs) in pairs {
            #expect(ours == theirs as String)
        }
        // The app runs on macOS 14, where the core matches this name as a plain string.
        if #available(macOS 15, *) {
            #expect(ImageIOKey.isoGainMap == kCGImageAuxiliaryDataTypeISOGainMap as String)
        }
    }

    @Test("the tab is offered for every name ImageIO reads, RAW files among them, and nothing else")
    func photoExtensions() {
        let names = AttributesController.photoExtensions
        for name in ["jpg", "jpeg", "heic", "png", "gif", "tif", "dng", "nef", "cr3", "arw", "webp"] {
            #expect(names.contains(name), "\(name)")
        }
        for name in ["mp4", "mkv", "flac", "mp3", "txt", "pdf", "zip"] {
            #expect(!names.contains(name), "\(name)")
        }
        #expect(names.isDisjoint(with: AttributesController.filmExtensions))
        #expect(names.isDisjoint(with: AttributesController.soundExtensions))
    }

    // MARK: - Words

    @Test("a shutter speed is a fraction up to a quarter second and seconds above it")
    func exposureTimes() {
        let number = { (text: String) in text.split(separator: " ").first.map(String.init) }
        #expect(number(PhotoDetailsText.exposureTime(1.0 / 60)) == "1/60")
        #expect(number(PhotoDetailsText.exposureTime(0.000_25)) == "1/4000")
        #expect(number(PhotoDetailsText.exposureTime(0.25)) == "1/4")
        #expect(number(PhotoDetailsText.exposureTime(30)) == "30")
        if readsEnglish {
            #expect(PhotoDetailsText.exposureTime(1.0 / 60) == "1/60 s")
            #expect(PhotoDetailsText.exposureTime(0.5) == "0\(point)5 s")
            #expect(PhotoDetailsText.exposureTime(2) == "2 s")
        }
    }

    @Test("the exposure line has what the camera recorded, and no bias where there was none")
    func exposureLine() throws {
        var details = PhotoDetails()
        #expect(PhotoDetailsText.exposure(details) == nil)
        details.exposureTime = 1.0 / 125
        details.fNumber = 8
        details.iso = 200
        details.exposureBias = 0
        let parts = try #require(PhotoDetailsText.exposure(details)).components(separatedBy: " · ")
        #expect(parts.count == 3)
        #expect(parts[1] == "f/8" && parts[2] == "ISO 200")
        details.exposureBias = -0.7
        details.fNumber = 2.8
        let biased = try #require(PhotoDetailsText.exposure(details)).components(separatedBy: " · ")
        #expect(biased.count == 4 && biased[3].hasSuffix(" EV") && !biased[3].hasPrefix("+"))
        if readsEnglish { #expect(biased[1] == "f/2\(point)8" && biased[3] == "-0\(point)7 EV") }
    }

    @Test("a rating is stars, and a photo rejected says so")
    func ratings() {
        #expect(PhotoDetailsText.rating(4) == "★★★★☆")
        #expect(PhotoDetailsText.rating(5) == "★★★★★")
        #expect(PhotoDetailsText.rating(1) == "★☆☆☆☆")
        #expect(!PhotoDetailsText.rating(-1).contains("★"))
        if readsEnglish { #expect(PhotoDetailsText.rating(-1) == "Rejected") }
    }

    @Test("a place is in degrees, minutes and seconds, each hemisphere its own word")
    func places() throws {
        let eiffel = try #require(PhotoLocation(latitude: 48.858222, longitude: 2.2945))
        let liberty = try #require(PhotoLocation(latitude: 40.6892, longitude: -74.0445))
        let sydney = try #require(PhotoLocation(latitude: -33.8568, longitude: 151.2153))
        let eiffelText = PhotoDetailsText.place(eiffel)
        #expect(eiffelText.contains("48°51′") && eiffelText.contains("2°17′"))
        let words = [eiffel, liberty, sydney].map(PhotoDetailsText.place)
        #expect(Set(words).count == 3)
        #expect(!words.contains { $0.contains("-") }, "the hemisphere carries the sign")
        if readsEnglish {
            #expect(words == [
                "48°51′29\(point)6″ N, 2°17′40\(point)2″ E",
                "40°41′21\(point)1″ N, 74°2′40\(point)2″ W",
                "33°51′24\(point)5″ S, 151°12′55\(point)1″ E"
            ])
        }
    }

    @Test("Show in Maps names the place to the Maps app, with the file's name on its pin")
    func mapsURL() throws {
        let place = try #require(PhotoLocation(latitude: -33.8568, longitude: 151.2153))
        let url = try #require(PhotoDetailsText.mapsURL(place, name: "Opera House.jpg"))
        #expect(url.absoluteString == "maps://?ll=-33.8568,151.2153&q=Opera%20House.jpg")
    }

    @Test(
        "a date with its offset names the zone; one without is the clock as written; one alone has no time"
    )
    func dates() throws {
        let zoned = try #require(PhotoDate(exif: "2026:09:15 12:54:44", offset: "+03:00"))
        let plain = try #require(PhotoDate(exif: "2026:09:15 12:54:44"))
        let zonedText = PhotoDetailsText.date(zoned)
        let plainText = PhotoDetailsText.date(plain)
        #expect(
            zonedText.contains("54:44") && plainText.contains("54:44"),
            "the clock as the camera read it"
        )
        #expect(zonedText.count > plainText.count && zonedText.hasPrefix(plainText.prefix(4)))
        let alone = try #require(PhotoDate(iptcDate: "20170717"))
        #expect(!PhotoDetailsText.date(alone).contains(":"))
        if readsEnglish { #expect(zonedText.hasSuffix("GMT+3")) }
    }

    @Test("the picture's size is turned as it is shown, and its colour lists what the file says")
    func pictureWords() throws {
        var details = PhotoDetails()
        details.pixelWidth = 4032
        details.pixelHeight = 3024
        details.orientation = 6
        let size = try #require(PhotoDetailsText.dimensions(details))
        #expect(size.hasPrefix("3024 × 4032 · "))
        if readsEnglish { #expect(size == "3024 × 4032 · 12\(point)2 MP") }
        details.pixelWidth = 600
        details.pixelHeight = 600
        #expect(PhotoDetailsText.dimensions(details) == "600 × 600", "no megapixels under one")

        details.colorModel = .rgb
        details.bitDepth = 8
        details.profileName = "Display P3"
        details.hasGainMap = true
        #expect(
            PhotoDetailsText.color(details) == "RGB · \(FilmDetailsText.bitDepth(8)) · Display P3 · HDR"
        )
        details.colorModel = .gray
        details.hasAlpha = true
        details.hasGainMap = false
        let gray = try #require(PhotoDetailsText.color(details)).components(separatedBy: " · ")
        #expect(gray.count == 4)
        if readsEnglish { #expect(gray.first == "Grayscale" && gray.last == "Alpha channel") }
        #expect(PhotoDetailsText.color(PhotoDetails()) == nil)
    }

    @Test("the rows come in groups, and a group the file says nothing for is left out")
    func sections() {
        var details = PhotoDetails()
        details.pixelWidth = 640
        details.pixelHeight = 480
        details.software = "Example Paint"
        #expect(
            PhotoDetailsText.sections(details).map { $0.map(\.value) } == [
                ["640 × 480", "Example Paint"]
            ]
        )

        details.title = "Harbour"
        details.cameraModel = "Example Camera"
        details.flashFired = true
        let sections = PhotoDetailsText.sections(details)
        #expect(sections.count == 3)
        #expect(sections.first?.map(\.value) == ["Harbour"])
        #expect(sections[1].first?.value == "Example Camera")
        if readsEnglish {
            #expect(sections[1].map(\.label) == ["Camera:", "Flash:"])
            #expect(sections[1].last?.value == "Fired")
        }
    }
}
