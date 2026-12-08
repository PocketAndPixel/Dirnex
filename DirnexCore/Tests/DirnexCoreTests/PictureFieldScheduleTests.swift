import Foundation
import Testing

@testable import DirnexCore

/// Interlaced pictures shown a field at a time (PLAN.md §M42 ▸ Deinterlacing): each field for half its
/// picture's time, with the pictures either side of it.
@Suite("Picture fields shown")
struct PictureFieldScheduleTests {
    private typealias Schedule = PictureFieldSchedule<String>

    private func drain(_ schedule: inout Schedule) -> [Schedule.Shown] {
        var shown: [Schedule.Shown] = []
        while let next = schedule.next() {
            shown.append(next)
        }
        return shown
    }

    @Test(
        "a progressive picture is shown whole once the next has come, and the last at the track's end"
    )
    func wholePictures() {
        var schedule = Schedule()
        schedule.add("a", scan: .progressive, time: 0, duration: 40)
        #expect(schedule.next()?.picture == nil, "held for the picture after it")
        schedule.add("b", scan: .progressive, time: 40, duration: 40)
        let first = drain(&schedule)
        #expect(first.map(\.picture) == ["a"])
        #expect(first.first?.field == nil)
        #expect(first.first?.time == 0 && first.first?.duration == 40)
        #expect(!schedule.isFinished)
        schedule.endOfTrack()
        #expect(drain(&schedule).map(\.picture) == ["b"])
        #expect(schedule.isFinished)
    }

    @Test(
        "an interlaced picture is shown as its two fields, each for half its time, with its neighbours"
    )
    func fields() {
        var schedule = Schedule()
        schedule.add("a", scan: .interlaced(topFieldFirst: true), time: 0, duration: 40)
        schedule.add("b", scan: .interlaced(topFieldFirst: false), time: 40, duration: 40)
        schedule.add("c", scan: .interlaced(topFieldFirst: true), time: 80, duration: 40)
        schedule.endOfTrack()
        let shown = drain(&schedule)
        #expect(shown.map(\.time) == [0, 20, 40, 60, 80, 100])
        #expect(shown.map(\.duration) == [20, 20, 20, 20, 20, 20])
        #expect(shown.map(\.picture) == ["a", "a", "b", "b", "c", "c"])
        #expect(shown.map { $0.field?.isSecond } == [false, true, false, true, false, true])
        #expect(shown.map { $0.field?.isTop } == [true, false, false, true, true, false])
        #expect(
            shown.map { $0.field?.previous } == ["a", "a", "a", "a", "b", "b"],
            "the first stands in for its own"
        )
        #expect(
            shown.map { $0.field?.next } == ["b", "b", "c", "c", "c", "c"],
            "and so does the last"
        )
    }

    @Test(
        "a picture lasts until the next, whatever length it states, and the last as long as the one before"
    )
    func lengths() {
        var schedule = Schedule()
        schedule.add("a", scan: .interlaced(topFieldFirst: true), time: 1000, duration: nil)
        schedule.add("b", scan: .progressive, time: 1033, duration: nil)
        schedule.add("c", scan: .interlaced(topFieldFirst: true), time: 1066, duration: nil)
        schedule.endOfTrack()
        let shown = drain(&schedule)
        #expect(shown.map(\.time) == [1000, 1016, 1033, 1066, 1082])
        #expect(shown.map(\.duration) == [16, 17, nil, 16, 17])
        #expect(shown[2].field == nil)
        #expect(shown[3].field?.previous == "b", "a progressive neighbour is still read")

        // mkvmerge states a field's length for interlaced MPEG-2: 20 ms, with pictures 40 ms apart.
        var stated = Schedule()
        for (index, name) in ["a", "b", "c"].enumerated() {
            stated.add(
                name,
                scan: .interlaced(topFieldFirst: true),
                time: Int64(index) * 40,
                duration: 20
            )
        }
        stated.endOfTrack()
        let fields = drain(&stated)
        #expect(fields.map(\.time) == [0, 20, 40, 60, 80, 100])
        #expect(fields.map(\.duration) == [20, 20, 20, 20, 20, 20])

        var alone = Schedule()
        alone.add("a", scan: .interlaced(topFieldFirst: false), time: 0, duration: nil)
        alone.endOfTrack()
        let only = drain(&alone)
        #expect(only.count == 1, "with no length to halve, the first field alone")
        #expect(only.first?.field?.isTop == false)
        #expect(only.first?.duration == nil)
    }

    @Test("a seek drops what is held, and the picture after it stands in for the one before")
    func reset() {
        var schedule = Schedule()
        schedule.add("a", scan: .interlaced(topFieldFirst: true), time: 0, duration: 40)
        schedule.add("b", scan: .interlaced(topFieldFirst: true), time: 40, duration: 40)
        schedule.reset()
        #expect(schedule.next()?.picture == nil)
        #expect(!schedule.isFinished)
        schedule.add("x", scan: .interlaced(topFieldFirst: true), time: 4000, duration: 40)
        schedule.endOfTrack()
        let shown = drain(&schedule)
        #expect(shown.map(\.picture) == ["x", "x"])
        #expect(shown.map { $0.field?.previous } == ["x", "x"])
    }
}
