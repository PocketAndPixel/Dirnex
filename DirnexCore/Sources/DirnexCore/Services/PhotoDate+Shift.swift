import Foundation

/// Moving a photo's date taken, for Get Info's change to several photos at once (PLAN.md §M46 ▸ Slice 8).
///
/// A batch fixes a camera whose clock was wrong: every photo's own clock moves by the same amount, so a
/// set taken over a week is still a week apart afterwards. The clock is the camera's, as written, so the
/// arithmetic is on the clock: an offset is fixed and has no daylight saving to cross, and a date with
/// no offset is read as UTC, which has none either.
public extension PhotoDate {
    /// The clock `seconds` later, earlier where negative, with the same offset. A date written without a
    /// time of day stays without one when the shift is whole days, and is otherwise taken as midnight, as
    /// EXIF, which always writes a time, has it. `nil` where the clock would leave the years 1 to 9999.
    func shifted(by seconds: Int) -> PhotoDate? {
        guard seconds != 0 else { return self }
        let moved = date.addingTimeInterval(TimeInterval(seconds))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents(
            [.era, .year, .month, .day, .hour, .minute, .second],
            from: moved
        )
        // Before year 1 the calendar counts years again in the era before it, from 1.
        guard parts.era == 1, let year = parts.year, let month = parts.month, let day = parts.day
        else { return nil }
        if hour == nil, seconds.isMultiple(of: Self.secondsInDay) {
            return PhotoDate(year: year, month: month, day: day, utcOffset: utcOffset)
        }
        return PhotoDate(
            year: year, month: month, day: day,
            hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0,
            utcOffset: utcOffset
        )
    }

    /// The same clock with `offset`, seconds east of UTC, or none: a camera set to the wrong zone keeps its
    /// clock and moves the moment, as the Image tab's zone does for one photo.
    func withOffset(_ offset: Int?) -> PhotoDate? {
        PhotoDate(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second,
            utcOffset: offset
        )
    }

    /// How far `other`'s clock is from this one's, each read as written whatever its offset: the shift that
    /// takes this clock to `other`'s. A missing time of day is midnight.
    func shift(to other: PhotoDate) -> Int {
        Int(other.clockAsUTC.timeIntervalSince(clockAsUTC).rounded())
    }

    /// The clock as written, read as UTC.
    private var clockAsUTC: Date {
        guard let offset = utcOffset else { return date }
        return date.addingTimeInterval(TimeInterval(offset))
    }

    private static let secondsInDay = 86400
}
