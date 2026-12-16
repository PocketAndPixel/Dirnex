import Foundation
import Testing

@testable import DirnexCore

/// A place typed or pasted into Get Info's Image tab (PLAN.md §M46 ▸ Slice 5), in the forms the maps
/// write it in. The place is a public landmark.
@Suite("Photo location parsing")
struct PhotoLocationParsingTests {
    private static func reads(_ text: String, _ latitude: Double, _ longitude: Double) -> Bool {
        guard let place = PhotoLocation(coordinates: text) else { return false }
        return abs(place.latitude - latitude) < 1e-6 && abs(place.longitude - longitude) < 1e-6
    }

    @Test("Decimal degrees, with signs or hemispheres, in either order")
    func decimal() {
        #expect(Self.reads("48.858222, 2.2945", 48.858222, 2.2945))
        #expect(Self.reads("48.858222 2.2945", 48.858222, 2.2945))
        #expect(Self.reads("  48.858222,2.2945 ", 48.858222, 2.2945))
        #expect(Self.reads("-33.8568, 151.2153", -33.8568, 151.2153))
        #expect(Self.reads("+40.6892, -74.0445", 40.6892, -74.0445))
        #expect(Self.reads("48.85822° N, 2.29450° E", 48.85822, 2.2945), "as Apple Maps copies it")
        #expect(Self.reads("33.8568° S, 151.2153° E", -33.8568, 151.2153))
        #expect(Self.reads("2.29450° E, 48.85822° N", 48.85822, 2.2945), "the hemispheres say which")
        #expect(Self.reads("N 48.85822, W 2.2945", 48.85822, -2.2945))
        #expect(
            Self.reads("48,858222; 2,2945", 48.858222, 2.2945),
            "a decimal comma beside a semicolon"
        )
        #expect(Self.reads("48.858222，2.2945", 48.858222, 2.2945), "a Chinese keyboard's comma")
        #expect(Self.reads("48.858222、2.2945", 48.858222, 2.2945), "a Japanese keyboard's")
        #expect(Self.reads("48,858222；2,2945", 48.858222, 2.2945))
        #expect(Self.reads("48.858222\u{3000}2.2945", 48.858222, 2.2945), "a full-width space")
    }

    @Test("Degrees, minutes and seconds, with straight quotes or curly ones")
    func sexagesimal() {
        let latitude = 48 + 51 / 60.0 + 29.6 / 3600
        let longitude = 2 + 17 / 60.0 + 40.2 / 3600
        #expect(Self.reads("48°51′29.6″ N, 2°17′40.2″ E", latitude, longitude))
        #expect(
            Self.reads("48°51'29.6\"N 2°17'40.2\"E", latitude, longitude),
            "as Google Maps writes it"
        )
        #expect(Self.reads("48° 51' 29.6\" N, 2° 17' 40.2\" E", latitude, longitude))
        #expect(Self.reads("48º51’29.6” n 2º17’40.2” e", latitude, longitude))
        let minutes: (Double, Double) = (48 + 51.4933 / 60, 2 + 17.67 / 60)
        #expect(Self.reads("48°51.4933', 2°17.67'", minutes.0, minutes.1), "decimal minutes")
        let south: Double = -(33 + 51 / 60.0 + 24.5 / 3600)
        let east: Double = 151 + 12 / 60.0 + 55.1 / 3600
        #expect(Self.reads("33°51′24.5″S 151°12′55.1″E", south, east))
    }

    @Test("Text that names no place, or names one twice, is refused")
    func refused() {
        for text in [
            "", "48.8", "48.8, 2.2, 1", "Paris", "91, 0", "0, 181", "48°61', 2", "48.5°30', 2",
            "48N, 2N", "2E, 48E", "-48S, 2", "48.8, 2.2x", "48,858222, 2,2945", "1e5, 2", "nan, 2"
        ] {
            #expect(PhotoLocation(coordinates: text) == nil, "\(text)")
        }
    }

    @Test("The field's text reads back as the place, with a full stop whatever the region")
    func roundTrip() throws {
        let place = try #require(
            PhotoLocation(latitude: -33.856784, longitude: 151.215297, altitude: 4)
        )
        #expect(place.coordinatesText == "-33.856784, 151.215297")
        let back = try #require(PhotoLocation(coordinates: place.coordinatesText))
        #expect(back.latitude == place.latitude && back.longitude == place.longitude)
        #expect(back.altitude == nil, "a typed place has no altitude")
        #expect(
            try #require(PhotoLocation(latitude: 48.5, longitude: 2)).coordinatesText == "48.5, 2"
        )
    }
}
