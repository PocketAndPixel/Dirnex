/// Where a photo was taken, from its GPS fields (PLAN.md §M46 ▸ Slice 3).
///
/// EXIF writes each coordinate without a sign and its hemisphere beside it ("50.46449", "N"), and the
/// altitude the same way, 0 for above the sea and 1 for below. Here they carry their signs.
public struct PhotoLocation: Equatable, Sendable {
    /// Degrees, north of the equator positive.
    public var latitude: Double
    /// Degrees, east of Greenwich positive.
    public var longitude: Double
    /// Metres above the sea, negative below it.
    public var altitude: Double?

    public init?(latitude: Double, longitude: Double, altitude: Double? = nil) {
        guard latitude.isFinite, longitude.isFinite, abs(latitude) <= 90, abs(longitude) <= 180
        else { return nil }
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude.flatMap { $0.isFinite ? $0 : nil }
    }

    /// A coordinate in degrees, minutes and tenths of a second, as a map writes it: 50°27′52.2″.
    public struct Sexagesimal: Equatable, Sendable {
        public var degrees: Int
        public var minutes: Int
        /// Tenths of a second, 0 to 599: a tenth is about 3 metres on the ground, which is finer than a
        /// phone's fix.
        public var tenthsOfSecond: Int
        /// Whether the coordinate is south or west of zero.
        public var isNegative: Bool

        /// The coordinate rounded to the nearest tenth of a second, carried into the minutes and the
        /// degrees, so 59.96″ reads as a whole minute more rather than as 60.0″.
        public init(_ value: Double) {
            let tenths = Int((abs(value) * 36000).rounded())
            degrees = tenths / 36000
            minutes = tenths % 36000 / 600
            tenthsOfSecond = tenths % 600
            isNegative = value < 0 && tenths > 0
        }

        /// The seconds, with their tenth.
        public var seconds: Double {
            Double(tenthsOfSecond) / 10
        }
    }
}
