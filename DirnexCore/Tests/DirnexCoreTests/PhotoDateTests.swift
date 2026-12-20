import Foundation
import Testing

@testable import DirnexCore

/// When and where a photo was taken, as the core reads its EXIF, IPTC and GPS fields (PLAN.md §M46 ▸
/// Slice 3): the clock with its offset in each spelling a writer uses, and a place with its hemispheres.
/// The rest of a photo's details are `PhotoDetailsTests`'.
@Suite("Photo details ▸ dates and places")
struct PhotoDateTests {
    // MARK: - Places

    @Test(
        "south and west are negative, below the sea is negative, and a coordinate already signed keeps it"
    )
    func hemispheres() {
        let sydney = PhotoDetails.location([
            "Latitude": 33.8568, "LatitudeRef": "S", "Longitude": 151.2153, "LongitudeRef": "E",
            "Altitude": 4.5, "AltitudeRef": 1
        ])
        #expect(sydney == PhotoLocation(latitude: -33.8568, longitude: 151.2153, altitude: -4.5))
        let liberty = PhotoDetails.location([
            "Latitude": "40.6892", "LatitudeRef": "n", "Longitude": 74.0445, "LongitudeRef": "W"
        ])
        #expect(liberty == PhotoLocation(latitude: 40.6892, longitude: -74.0445))
        let signed = PhotoDetails.location(["Latitude": -33.8568, "Longitude": -74.0445])
        #expect(signed?.latitude == -33.8568 && signed?.longitude == -74.0445)
        #expect(PhotoDetails.location(["Latitude": 1.0]) == nil, "a latitude with no longitude")
    }

    @Test(
        "a coordinate in degrees, minutes and tenths of a second, carried where the tenth rounds up"
    )
    func sexagesimal() {
        let eiffel = PhotoLocation.Sexagesimal(48.858222)
        #expect([eiffel.degrees, eiffel.minutes, eiffel.tenthsOfSecond] == [48, 51, 296] as [Int])
        #expect(eiffel.seconds == 29.6 && !eiffel.isNegative)
        let carried = PhotoLocation.Sexagesimal(10.999_999)
        #expect([carried.degrees, carried.minutes, carried.tenthsOfSecond] == [11, 0, 0] as [Int])
        let west = PhotoLocation.Sexagesimal(-74.0445)
        #expect(
            [west.degrees, west.minutes, west.tenthsOfSecond] == [74, 2, 402] as [Int] && west.isNegative
        )
        #expect(!PhotoLocation.Sexagesimal(-0.000_001).isNegative, "nought is neither side")
    }

    // MARK: - Dates

    @Test("EXIF's clock with its offset in each spelling, and without seconds or with dashes")
    func exifDates() throws {
        let behind = try #require(PhotoDate(exif: "2024:02:29 18:05:00", offset: "-05:30"))
        #expect(behind.utcOffset == -(5 * 3600 + 30 * 60))
        #expect(behind.date == Date(timeIntervalSince1970: 1_709_249_700), "23:35 UTC")
        #expect(PhotoDate(exif: "2024:02:29 18:05:00", offset: "+0300")?.utcOffset == 3 * 3600)
        #expect(PhotoDate(exif: "2024:02:29 18:05:00", offset: "Z")?.utcOffset == 0)
        #expect(PhotoDate(exif: "2024:02:29 18:05:00", offset: "+25:00")?.utcOffset == nil)
        #expect(PhotoDate(exif: "2024:02:29 18:05:00", offset: "   ")?.utcOffset == nil)

        let short = try #require(PhotoDate(exif: "2024-02-29 18:05"))
        #expect(short.second == 0 && short.minute == 5)
        #expect(PhotoDate(exif: "2023:02:29 18:05:00") == nil, "no 29 February in 2023")
        #expect(PhotoDate(exif: "2024:02:29 24:00:00") == nil)
        #expect(PhotoDate(exif: "24:02:29 18:05:00") == nil, "a year of two digits")
        #expect(PhotoDate(exif: "2024:02:29") == nil, "a date with no time is not EXIF's")
        #expect(PhotoDate(exif: "2024:02:29 18:05:00.123")?.second == 0, "sub-seconds are not read")
    }

    @Test("IPTC's date alone has no time, and its time may carry the offset")
    func iptcDates() throws {
        let alone = try #require(PhotoDate(iptcDate: "20170717"))
        #expect(
            alone.hour == nil && alone.minute == nil && alone.second == nil && alone.utcOffset == nil
        )
        let local = try #require(PhotoDate(iptcDate: "20170717", time: "150918"))
        #expect([local.hour, local.minute, local.second] == [15, 9, 18] && local.utcOffset == nil)
        let behind = try #require(PhotoDate(iptcDate: "20170717", time: "150918-0400"))
        #expect(behind.utcOffset == -4 * 3600)
        #expect(PhotoDate(iptcDate: "20171317") == nil)
        #expect(PhotoDate(iptcDate: "2017")?.year == nil)
        #expect(
            PhotoDate(iptcDate: "20170717", time: "1509")?.hour == nil,
            "a short time is left out"
        )
    }
}
