import Foundation
import Testing

@testable import DirnexCore

/// A date taken moved by an amount, or put in another zone (PLAN.md §M46 ▸ Slice 8): the arithmetic is on
/// the camera's clock as written.
@Suite("Photo date shift")
struct PhotoDateShiftTests {
    private static func date(
        _ year: Int, _ month: Int, _ day: Int,
        _ hour: Int? = nil, _ minute: Int? = nil, _ second: Int? = nil,
        offset: Int? = nil
    ) throws -> PhotoDate {
        try #require(PhotoDate(
            year: year, month: month, day: day,
            hour: hour, minute: minute, second: second,
            utcOffset: offset
        ))
    }

    @Test("A shift moves the clock across an hour, a day, a month and a year, either way")
    func shifts() throws {
        let clock = try Self.date(2019, 12, 31, 22, 30, 15)
        #expect(clock.shifted(by: 2 * 3600) == (try Self.date(2020, 1, 1, 0, 30, 15)))
        #expect(
            clock.shifted(by: -(22 * 3600 + 30 * 60 + 16)) == (
                try Self.date(2019, 12, 30, 23, 59, 59)
            )
        )
        #expect(
            clock.shifted(by: 61 * 86400) == (try Self.date(2020, 3, 1, 22, 30, 15)),
            "2020 is a leap year"
        )
        #expect(clock.shifted(by: 0) == clock)
    }

    @Test("The offset stays, and a clock with none crosses no daylight saving")
    func offsets() throws {
        let east = try Self.date(2025, 3, 30, 1, 30, 0, offset: 3 * 3600)
        #expect(east.shifted(by: 3600) == (try Self.date(2025, 3, 30, 2, 30, 0, offset: 3 * 3600)))
        // The night Europe moves its clocks: a clock in no zone still reads 02:30 an hour on.
        let none = try Self.date(2025, 3, 30, 1, 30, 0)
        #expect(none.shifted(by: 3600) == (try Self.date(2025, 3, 30, 2, 30, 0)))
    }

    @Test("A date without a time stays one for whole days, and takes midnight's time otherwise")
    func dateAlone() throws {
        let day = try Self.date(2008, 2, 28)
        let twoDays = day.shifted(by: 2 * 86400)
        #expect(twoDays == (try Self.date(2008, 3, 1)))
        #expect(twoDays?.hour == nil)
        #expect(day.shifted(by: 90 * 60) == (try Self.date(2008, 2, 28, 1, 30, 0)))
        #expect(day.shifted(by: -1) == (try Self.date(2008, 2, 27, 23, 59, 59)))
    }

    @Test("A shift past the year 9999 or before year 1 gives no date")
    func outOfRange() throws {
        #expect(try Self.date(9999, 12, 31, 23, 0, 0).shifted(by: 3600) == nil)
        #expect(try Self.date(1, 1, 1, 0, 0, 0).shifted(by: -1) == nil)
    }

    @Test("A new zone keeps the clock and moves the moment; none takes the offset away")
    func zones() throws {
        let clock = try Self.date(2024, 7, 14, 9, 0, 0, offset: 2 * 3600)
        let tokyo = try #require(clock.withOffset(9 * 3600))
        #expect(tokyo.hour == 9 && tokyo.utcOffset == 9 * 3600)
        #expect(tokyo.date.timeIntervalSince(clock.date) == -7 * 3600)
        let none = try #require(clock.withOffset(nil))
        #expect(none == (try Self.date(2024, 7, 14, 9, 0, 0)))
        #expect(try Self.date(2024, 7, 14).withOffset(3600)?.hour == nil, "a date alone stays one")
    }

    @Test("shift(to:) is the shift between two clocks as written, whatever their offsets")
    func shiftBetween() throws {
        let first = try Self.date(2024, 7, 14, 9, 0, 0, offset: 2 * 3600)
        let later = try Self.date(2024, 7, 15, 11, 30, 5, offset: -5 * 3600)
        let shift = first.shift(to: later)
        #expect(shift == 86400 + 2 * 3600 + 30 * 60 + 5)
        let moved = try #require(first.shifted(by: shift))
        #expect((moved.year, moved.month, moved.day, moved.hour, moved.minute, moved.second) == (
            2024, 7, 15, 11, 30, 5
        ))
        #expect(later.shift(to: first) == -shift)
        #expect(try Self.date(2024, 7, 14).shift(to: first) == 9 * 3600, "a date alone is midnight")
    }
}
