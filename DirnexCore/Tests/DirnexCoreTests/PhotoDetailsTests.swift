import Foundation
import Testing

@testable import DirnexCore

/// Get Info's photo details as the core reads them (PLAN.md §M46 ▸ Slice 3), from ImageIO's property
/// dictionaries made by hand.
///
/// Each dictionary has the shape ImageIO gave for a kind of picture on the development Mac on
/// 2026-12-16: an iPhone's HEIC, an Android phone's JPEG, a Nikon's NEF, a JPEG whose words are XMP, a
/// PNG and a GIF. The values are made up, and the places are public landmarks. The reading was also run
/// over the 1 285 JPEGs there and held to `ffprobe`'s own EXIF parser field by field; the differences
/// left are PLAN.md's. The app's tests hold `ImageIOKey`'s spellings to ImageIO's constants and read a
/// picture ImageIO wrote.
@Suite("Photo details")
struct PhotoDetailsTests {
    // MARK: - Shapes of real pictures

    @Test(
        "an iPhone's HEIC: turned upright, its camera and exposure, the clock's offset and a gain map"
    )
    func iPhone() throws {
        let properties: [String: Any] = [
            "PixelWidth": 4032, "PixelHeight": 3024, "Orientation": 6,
            "ColorModel": "RGB", "Depth": 8, "ProfileName": "Display P3",
            "{TIFF}": [
                "Make": "Apple", "Model": "iPhone 17 Pro", "Software": "26.6.1", "Orientation": 6
            ],
            "{Exif}": [
                "ExposureTime": 1.0 / 60, "FNumber": 2.2, "ISOSpeedRatings": [1250],
                "ExposureBiasValue": 0, "FocalLength": 2.22, "FocalLenIn35mmFilm": 24, "Flash": 16,
                "LensModel": "iPhone 17 Pro back triple camera 2.22mm f/2.2",
                "DateTimeOriginal": "2026:09:15 12:54:44", "OffsetTimeOriginal": "+03:00",
                "SubsecTimeOriginal": "495"
            ]
        ]
        let fileContents: [String: Any] = [
            "{FileContents}": [
                "ImageCount": 1,
                "Images": [[
                    "ImageIndex": 0, "Width": 4032, "Height": 3024,
                    "AuxiliaryData": [
                        [
                            "AuxiliaryDataType": "kCGImageAuxiliaryDataTypeSemanticSegmentationSkyMatte"
                        ],
                        ["AuxiliaryDataType": "kCGImageAuxiliaryDataTypeHDRGainMap"],
                        ["AuxiliaryDataType": "kCGImageAuxiliaryDataTypeISOGainMap"]
                    ]
                ]]
            ]
        ]
        let details = PhotoDetails(properties: properties, fileContents: fileContents)
        #expect(details.pixelWidth == 4032 && details.pixelHeight == 3024)
        let shown = try #require(details.displayedSize)
        #expect(shown.width == 3024 && shown.height == 4032, "a phone held upright")
        #expect(details.colorModel == .rgb && details.bitDepth == 8)
        #expect(details.profileName == "Display P3")
        #expect(details.hasGainMap && !details.hasAlpha)
        #expect(details.camera == "Apple iPhone 17 Pro")
        #expect(details.lens == "iPhone 17 Pro back triple camera 2.22mm f/2.2")
        #expect(details.exposureTime == 1.0 / 60 && details.fNumber == 2.2 && details.iso == 1250)
        #expect(details.exposureBias == 0, "a bias of none is said, not left out")
        #expect(details.focalLength == 2.22 && details.focalLengthIn35mmFilm == 24)
        #expect(details.flashFired == false)
        #expect(details.software == "26.6.1")

        let taken = try #require(details.dateTaken)
        #expect([taken.year, taken.month, taken.day] == [2026, 9, 15] as [Int])
        #expect([taken.hour, taken.minute, taken.second] == [12, 54, 44])
        #expect(taken.utcOffset == 3 * 3600)
        #expect(taken.date == Date(timeIntervalSince1970: 1_789_466_084), "09:54:44 UTC")
        #expect(taken.timeZone.secondsFromGMT() == 3 * 3600)
        #expect(details.location == nil && details.rating == nil && details.keywords.isEmpty)
    }

    @Test("an Android phone's JPEG: its place, its height and a wall clock with no offset")
    func androidPhone() throws {
        let details = PhotoDetails(properties: [
            "PixelWidth": 4032, "PixelHeight": 3024, "ColorModel": "RGB", "Depth": 8,
            "ProfileName": "sRGB IEC61966-2.1",
            "{TIFF}": [
                "Make": "motorola",
                "Model": "Moto G (5) Plus",
                "Software": "example-user 8.1.0"
            ],
            "{Exif}": [
                "ExposureTime": 0.058823529, "FNumber": 1.7, "ISOSpeedRatings": [640], "Flash": 16,
                "FocalLength": 4.28, "DateTimeOriginal": "2020:08:24 23:29:01"
            ],
            "{GPS}": [
                "Latitude": 48.858222, "LatitudeRef": "N", "Longitude": 2.2945, "LongitudeRef": "E",
                "Altitude": 139.3, "AltitudeRef": 0, "MapDatum": "WGS-84"
            ]
        ])
        #expect(details.camera == "motorola Moto G (5) Plus", "a model that does not name its maker")
        #expect(details.orientation == 1)
        let shown = try #require(details.displayedSize)
        #expect(shown.width == 4032 && shown.height == 3024)
        #expect(
            details.focalLengthIn35mmFilm == nil && details.lens == nil && details.exposureBias == nil
        )
        #expect(
            details.location == PhotoLocation(
                latitude: 48.858222,
                longitude: 2.2945,
                altitude: 139.3
            )
        )
        let taken = try #require(details.dateTaken)
        #expect(taken.utcOffset == nil)
        #expect(taken.timeZone == .gmt)
        #expect(
            taken.date == Date(timeIntervalSince1970: 1_598_311_741),
            "the wall clock read as UTC, so a formatter in UTC writes 23:29:01 back"
        )
        #expect(!details.hasGainMap)
    }

    @Test(
        "a Nikon's NEF: its lens from the camera's own dictionary, 16 bits, and a rating of 0 is none"
    )
    func nikonRaw() {
        let details = PhotoDetails(properties: [
            "PixelWidth": 6000, "PixelHeight": 4000, "Orientation": 1, "ColorModel": "RGB",
            "Depth": 16,
            "{TIFF}": ["Make": "NIKON CORPORATION", "Model": "NIKON D5500", "Software": "Ver.1.01 "],
            "{Exif}": [
                "ExposureTime": 1.0 / 60, "FNumber": 13, "ISOSpeedRatings": [100],
                "ExposureBiasValue": -0.7,
                "FocalLength": 18, "FocalLenIn35mmFilm": 27, "Flash": 16, "ExposureProgram": 3,
                "DateTimeOriginal": "2018:06:05 09:03:57",
                "UserComment": String(repeating: "\0", count: 36)
            ],
            "{ExifAux}": [
                "LensModel": "AF-S DX Nikkor 18-140mm f/3.5-5.6G ED VR",
                "SerialNumber": 1_234_567
            ],
            "{IPTC}": ["StarRating": 0]
        ])
        #expect(details.camera == "NIKON D5500", "the maker's name is in the model already")
        #expect(details.lens == "AF-S DX Nikkor 18-140mm f/3.5-5.6G ED VR")
        #expect(details.bitDepth == 16)
        #expect(details.fNumber == 13 && details.exposureBias == -0.7)
        #expect(details.software == "Ver.1.01", "trimmed")
        #expect(details.rating == nil)
        #expect(details.caption == nil, "a comment of NULs is not a caption")
    }

    @Test("a JPEG whose words are XMP: ImageIO's IPTC part holds them, and the TIFF's are second")
    func wordsFromXMP() throws {
        let details = PhotoDetails(properties: [
            "{IPTC}": [
                "ObjectName": "Harbour at Dawn", "Caption/Abstract": "Boats\nleaving early",
                "Keywords": ["harbour", " boats ", ""], "Byline": ["Jane Example", "John Example"],
                "CopyrightNotice": "© 2021 Jane Example", "StarRating": 4,
                "DateCreated": "20210601", "TimeCreated": "102030+0200"
            ],
            "{TIFF}": ["Copyright": "© 2021 Jane Example", "Artist": "Someone Else"]
        ])
        #expect(details.title == "Harbour at Dawn")
        #expect(details.caption == "Boats\nleaving early")
        #expect(details.keywords == ["harbour", "boats"])
        #expect(
            details.creators == ["Jane Example", "John Example"],
            "IPTC's byline before the TIFF's artist"
        )
        #expect(details.copyright == "© 2021 Jane Example")
        #expect(details.rating == 4)
        let taken = try #require(details.dateTaken, "IPTC's date where EXIF gives none")
        #expect([taken.hour, taken.minute, taken.second] == [10, 20, 30])
        #expect(taken.utcOffset == 2 * 3600)

        let fallbacks = PhotoDetails(properties: [
            "{TIFF}": ["Copyright": "© Example", "Artist": "Someone Else"],
            "{IPTC}": ["Keywords": "single", "StarRating": -1]
        ])
        #expect(fallbacks.copyright == "© Example" && fallbacks.creators == ["Someone Else"])
        #expect(fallbacks.keywords == ["single"], "a keyword given alone rather than in a list")
        #expect(fallbacks.rating == -1, "rejected")
    }

    @Test("a PNG: grey with alpha, 16 bits, and the program its own dictionary names")
    func png() {
        let details = PhotoDetails(properties: [
            "PixelWidth": 640, "PixelHeight": 480, "ColorModel": "Gray", "Depth": 16,
            "HasAlpha": true,
            "{PNG}": ["Software": "Example Paint 4.0", "InterlaceType": 0]
        ])
        #expect(details.colorModel == .gray && details.bitDepth == 16 && details.hasAlpha)
        #expect(details.software == "Example Paint 4.0")
        #expect(details.camera == nil && details.dateTaken == nil && details.imageCount == 1)
        #expect(!details.isAnimated)
    }

    @Test("an animation's frames have delays, and an icon's sizes do not")
    func frames() {
        let gif = PhotoDetails(
            properties: ["PixelWidth": 64, "PixelHeight": 64, "{GIF}": ["DelayTime": 0.1]],
            imageCount: 12
        )
        #expect(gif.imageCount == 12 && gif.isAnimated)
        let still = PhotoDetails(properties: ["{GIF}": ["DelayTime": 0.1]], imageCount: 1)
        #expect(!still.isAnimated, "one frame is no animation")
        let icon = PhotoDetails(properties: ["PixelWidth": 256, "PixelHeight": 256], imageCount: 3)
        #expect(icon.imageCount == 3 && !icon.isAnimated)
        #expect(PhotoDetails(properties: [:], imageCount: 0).imageCount == 1)
    }

    @Test("the gain map is the shown picture's, not another's in the file")
    func gainMapOfThePrimaryImage() {
        let contents: [String: Any] = ["{FileContents}": ["Images": [
            ["ImageIndex": 0],
            [
                "ImageIndex": 1,
                "AuxiliaryData": [["AuxiliaryDataType": "kCGImageAuxiliaryDataTypeHDRGainMap"]]
            ]
        ]]]
        #expect(!PhotoDetails(properties: [:], fileContents: contents, imageIndex: 0).hasGainMap)
        #expect(PhotoDetails(properties: [:], fileContents: contents, imageIndex: 1).hasGainMap)
        #expect(
            !PhotoDetails(properties: [:], fileContents: ["{FileContents}": "nonsense"]).hasGainMap
        )
    }

    // MARK: - What a camera leaves blank or writes badly

    @Test("blank and impossible fields say nothing")
    func blanks() {
        let details = PhotoDetails(properties: [
            "PixelWidth": 0, "Orientation": 9, "ColorModel": "Indexed", "Depth": "8",
            "{TIFF}": ["Make": "   ", "Model": "\0\0"],
            "{Exif}": [
                "DateTimeOriginal": "0000:00:00 00:00:00",
                "DateTimeDigitized": "    :  :     :  :  ",
                "FNumber": 0, "ExposureTime": "0.004", "ISOSpeedRatings": "400", "Flash": 32,
                "FocalLength": Double.nan
            ],
            "{IPTC}": ["StarRating": 6, "ObjectName": ""],
            "{GPS}": ["Latitude": 91.0, "Longitude": 10.0]
        ])
        #expect(details.pixelWidth == nil && details.displayedSize == nil)
        #expect(details.orientation == 1, "an orientation past 8 is none")
        #expect(details.colorModel == nil, "a model ImageIO does not name")
        #expect(details.bitDepth == 8, "a number written as text")
        #expect(details.camera == nil)
        #expect(details.dateTaken == nil)
        #expect(details.fNumber == nil && details.focalLength == nil)
        #expect(details.exposureTime == 0.004 && details.iso == 400)
        #expect(details.flashFired == nil, "a camera with no flash")
        #expect(details.rating == nil && details.title == nil)
        #expect(details.location == nil, "a latitude past the pole")
    }

    @Test("the flash's bits: fired, fired on its own, did not, and none to fire")
    func flash() {
        #expect(PhotoDetails.flashFired(0) == false)
        #expect(PhotoDetails.flashFired(1) == true)
        #expect(PhotoDetails.flashFired(9) == true)
        #expect(PhotoDetails.flashFired(16) == false)
        #expect(PhotoDetails.flashFired(24) == false)
        #expect(PhotoDetails.flashFired(25) == true)
        #expect(PhotoDetails.flashFired(32) == nil)
    }

    @Test("a camera's name: the model alone where it names its maker, in any case, and either alone")
    func cameraName() {
        func camera(_ make: String?, _ model: String?) -> String? {
            var details = PhotoDetails()
            details.cameraMake = make
            details.cameraModel = model
            return details.camera
        }
        #expect(camera("Canon", "Canon EOS 550D") == "Canon EOS 550D")
        #expect(camera("NIKON CORPORATION", "NIKON D5500") == "NIKON D5500")
        #expect(camera("SONY", "ILCE-7M4") == "SONY ILCE-7M4")
        #expect(camera("Nokia", "nokia Lumia 1320") == "nokia Lumia 1320")
        #expect(camera("FUJIFILM", nil) == "FUJIFILM")
        #expect(camera(nil, "HERO7 Black") == "HERO7 Black")
        #expect(camera(nil, nil) == nil)
    }
}

extension PhotoDetailsTests {
    /// ImageIO gives it as IPTC's creator too, but only once the file has XMP (probed 2026-12-19).
    @Test("a PNG's Author is its creator, where nothing else names one")
    func pngAuthor() {
        #expect(
            PhotoDetails(properties: ["{PNG}": ["Author": "Ann Smith"]]).creators == ["Ann Smith"]
        )
        let both: [String: Any] = [
            "{PNG}": ["Author": "Ann Smith"],
            "{IPTC}": ["Byline": ["Bob", "Cy"]]
        ]
        #expect(PhotoDetails(properties: both).creators == ["Bob", "Cy"])
    }
}
