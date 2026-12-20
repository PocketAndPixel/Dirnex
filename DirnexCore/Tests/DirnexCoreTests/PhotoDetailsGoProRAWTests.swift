import Foundation
import Testing

@testable import DirnexCore

/// A GoPro RAW's details as the core reads them (PLAN.md §M46 ▸ Slice 13), from ImageIO's property
/// dictionary made by hand.
///
/// The dictionary has the shape ImageIO gave for both HERO7 files on the development Mac on 2026-12-19:
/// ImageIO reads the metadata but never decodes the picture, so there is no `PixelWidth`, `PixelHeight`,
/// colour model, depth or profile, and the size is the DNG's `DefaultCropSize`. The exposure values are
/// made up.
@Suite("Photo details: a GoPro RAW")
struct PhotoDetailsGoProRAWTests {
    /// ImageIO's answer for a GoPro RAW, with `dng` as its DNG part.
    private static func properties(
        orientation: Int = 2,
        dng: [String: Any] = ["DefaultCropSize": [4000, 3000]],
        extra: [String: Any] = [:]
    ) -> [String: Any] {
        var properties: [String: Any] = [
            "Orientation": orientation,
            "{DNG}": dng.merging([
                "DNGVersion": [1, 3, 0, 0], "UniqueCameraModel": "GoPro HERO7 Black",
                "ActiveArea": [0, 0, 3000, 4000], "WhiteLevel": [16383]
            ]) { own, _ in own },
            "{TIFF}": [
                "Make": "GoPro", "Model": "HERO7 Black", "Software": "HD7.01.01.90.00",
                "Compression": 9, "PhotometricInterpretation": 32803, "Orientation": orientation
            ],
            "{Exif}": [
                "ExposureTime": 1.0 / 400, "FNumber": 2.8, "ISOSpeedRatings": [200],
                "FocalLength": 3, "FocalLenIn35mmFilm": 15, "Flash": 32,
                "DateTimeOriginal": "2026:06:01 10:20:30"
            ]
        ]
        properties.merge(extra) { _, new in new }
        return properties
    }

    @Test("its size is the DNG's crop, beside its camera and exposure, with no colour")
    func goProRAW() throws {
        let details = PhotoDetails(properties: Self.properties())
        #expect(details.pixelWidth == 4000 && details.pixelHeight == 3000)
        let shown = try #require(details.displayedSize)
        #expect(shown.width == 4000 && shown.height == 3000, "a mirror does not turn it")
        #expect(details.colorModel == nil && details.bitDepth == nil && details.profileName == nil)
        #expect(details.camera == "GoPro HERO7 Black")
        #expect(details.exposureTime == 1.0 / 400 && details.fNumber == 2.8 && details.iso == 200)
        #expect(details.focalLength == 3 && details.focalLengthIn35mmFilm == 15)
        #expect(details.flashFired == nil, "a GoPro has no flash to fire")
        #expect(details.dateTaken?.year == 2026 && details.dateTaken?.second == 30)
        #expect(details.software == "HD7.01.01.90.00")
    }

    @Test("the crop size is turned by the orientation, as a stored size is")
    func cropSizeIsTurned() throws {
        let details = PhotoDetails(properties: Self.properties(orientation: 6))
        let shown = try #require(details.displayedSize)
        #expect(shown.width == 3000 && shown.height == 4000)
    }

    @Test("a pixel size wins over the crop size, and one half there gives way to the crop whole")
    func pixelSizeWins() {
        let decoded = PhotoDetails(properties: Self.properties(
            extra: ["PixelWidth": 6000, "PixelHeight": 4000]
        ))
        #expect(decoded.pixelWidth == 6000 && decoded.pixelHeight == 4000)

        // Never a width from one place and a height from the other.
        let halfThere = PhotoDetails(properties: Self.properties(extra: ["PixelWidth": 6000]))
        #expect(halfThere.pixelWidth == 4000 && halfThere.pixelHeight == 3000)
    }

    @Test("a crop size that is short, long, zero, negative, fractional or not a list gives no size")
    func badCropSize() {
        let crops: [Any] = [
            [4000], [4000, 3000, 1], [0, 3000], [4000, -3000], [4000.5, 3000], [Any](), 4000,
            "4000 3000", ["wide", "tall"]
        ]
        for crop in crops {
            let details = PhotoDetails(properties: Self.properties(dng: ["DefaultCropSize": crop]))
            #expect(details.pixelWidth == nil && details.pixelHeight == nil, "\(crop)")
            #expect(details.displayedSize == nil, "\(crop)")
        }
    }

    @Test("a crop size written as text or as fractions that are whole still reads")
    func cropSizeAsTextOrWholeFractions() {
        let text = PhotoDetails(
            properties: Self.properties(dng: ["DefaultCropSize": ["4000", "3000"]])
        )
        #expect(text.pixelWidth == 4000 && text.pixelHeight == 3000)
        let rational = PhotoDetails(
            properties: Self.properties(dng: ["DefaultCropSize": [4000.0, 3000.0]])
        )
        #expect(rational.pixelWidth == 4000 && rational.pixelHeight == 3000)
    }

    @Test("a picture with neither a pixel size nor a DNG part still has none")
    func noSizeAnywhere() {
        let details = PhotoDetails(properties: ["{TIFF}": ["Make": "GoPro"]])
        #expect(details.pixelWidth == nil && details.displayedSize == nil)
    }
}
