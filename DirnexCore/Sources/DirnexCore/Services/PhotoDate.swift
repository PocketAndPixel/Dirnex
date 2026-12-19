import Foundation

/// When a photo was taken, as its camera's clock read it (PLAN.md §M46 ▸ Slice 3).
///
/// EXIF writes the wall clock, "2026:09:15 12:54:44", and only since EXIF 2.31 that clock's offset from
/// UTC beside it (`OffsetTimeOriginal`). Of the 1 811 photos with a date on the development Mac
/// (probed 2026-12-16), one carried the offset: an iPhone's. So the time is kept as written, and the
/// moment it names is known only where the offset is.
public struct PhotoDate: Equatable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int
    /// The time of day, `nil` for a date alone: IPTC's `DateCreated` with no `TimeCreated`.
    public var hour: Int?
    public var minute: Int?
    public var second: Int?
    /// Seconds east of UTC, where the file says.
    public var utcOffset: Int?

    /// The wall clock in `timeZone`: the moment itself where the offset is known, and otherwise the
    /// time as written, read as UTC so that a formatter set to UTC writes it back unchanged.
    public let date: Date

    /// The offset's zone, or UTC where the file gives none (`date`).
    public var timeZone: TimeZone {
        utcOffset.flatMap(TimeZone.init(secondsFromGMT:)) ?? .gmt
    }

    /// A date with its time of day, or `nil` where the parts are not a day and a time that exist:
    /// "0000:00:00 00:00:00", a 30 February, an hour 24.
    public init?(
        year: Int, month: Int, day: Int,
        hour: Int? = nil, minute: Int? = nil, second: Int? = nil,
        utcOffset: Int? = nil
    ) {
        let zone = utcOffset.flatMap(TimeZone.init(secondsFromGMT:)) ?? .gmt
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let components = DateComponents(
            calendar: calendar, timeZone: zone,
            year: year, month: month, day: day,
            hour: hour ?? 0, minute: minute ?? 0, second: second ?? 0
        )
        guard (1...9999).contains(year), components.isValidDate,
              let date = calendar.date(from: components) else { return nil }
        self.year = year
        self.month = month
        self.day = day
        self.hour = hour
        self.minute = minute
        self.second = second
        self.utcOffset = utcOffset
        self.date = date
    }

    /// EXIF's "YYYY:MM:DD HH:MM:SS", with the offset its `OffsetTime…` field gives ("+03:00"). The
    /// seconds may be missing, and a dash may stand for a colon.
    public init?(exif text: String, offset: String? = nil) {
        let numbers = Self.digitRuns(text)
        guard numbers.count >= 5, numbers[0].count == 4 else { return nil }
        let values = numbers.prefix(6).compactMap { $0.count <= 4 ? Int($0) : nil }
        guard values.count == min(numbers.count, 6) else { return nil }
        self.init(
            year: values[0], month: values[1], day: values[2],
            hour: values[3], minute: values[4], second: values.count > 5 ? values[5] : 0,
            utcOffset: offset.flatMap(Self.offset)
        )
    }

    /// IPTC's `DateCreated`, "CCYYMMDD", and `TimeCreated`, "HHMMSS" with its offset after it where the
    /// writer knew it: "102030+0200".
    public init?(iptcDate date: String, time: String? = nil) {
        let digits = date.filter(\.isASCII).filter(\.isNumber)
        guard digits.count == 8, let year = Int(digits.prefix(4)),
              let month = Int(digits.dropFirst(4).prefix(2)),
              let day = Int(digits.suffix(2)) else { return nil }
        guard let time else {
            self.init(year: year, month: month, day: day)
            return
        }
        let clock = time.prefix { $0 != "+" && $0 != "-" }
        let digitsOfTime = clock.filter(\.isASCII).filter(\.isNumber)
        guard digitsOfTime.count == 6, let hour = Int(digitsOfTime.prefix(2)),
              let minute = Int(digitsOfTime.dropFirst(2).prefix(2)),
              let second = Int(digitsOfTime.suffix(2)) else {
            self.init(year: year, month: month, day: day)
            return
        }
        self.init(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second,
            utcOffset: Self.offset(String(time.dropFirst(clock.count)))
        )
    }

    /// Seconds east of UTC from "+03:00", "-0530" or "Z", or `nil` for anything else, an offset past
    /// ±18 hours among it.
    static func offset(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text == "Z" { return 0 }
        guard let sign = text.first, sign == "+" || sign == "-" else { return nil }
        let digits = text.dropFirst().filter { $0 != ":" }
        guard digits.count == 4, digits.allSatisfy(\.isASCII), let hours = Int(digits.prefix(2)),
              let minutes = Int(digits.suffix(2)), hours <= 18, minutes < 60 else { return nil }
        let seconds = hours * 3600 + minutes * 60
        return sign == "-" ? -seconds : seconds
    }

    /// The runs of ASCII digits in `text`, in order.
    private static func digitRuns(_ text: String) -> [Substring] {
        text.split { !($0.isASCII && $0.isNumber) }
    }
}
