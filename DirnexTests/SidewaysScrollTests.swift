import AppKit
import Testing

@testable import Dirnex

/// Whose a wheel or a swipe over Brief view is (PLAN.md §M47 Slice 8). AppKit scrolls nothing
/// by a swipe made up here, so these say whose one is and not what AppKit does with its own.
@MainActor
@Suite("Scrolling sideways")
struct SidewaysScrollTests {
    /// As the system sends it, and by the way the content goes: down and right are positive here.
    static func event(
        down: Int32 = 0, right: Int32 = 0, _ unit: CGScrollEventUnit = .pixel,
        phase: NSEvent.Phase = [], momentum: NSEvent.Phase = []
    ) throws -> NSEvent {
        let event = try #require(CGEvent(
            scrollWheelEvent2Source: nil, units: unit, wheelCount: 2,
            wheel1: -down, wheel2: -right, wheel3: 0
        ))
        // The numbers of `CGScrollPhase` and `CGMomentumScrollPhase`.
        let phases: [NSEvent.Phase.RawValue: Int64] = [
            NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2,
            NSEvent.Phase.ended.rawValue: 4, NSEvent.Phase.cancelled.rawValue: 8,
            NSEvent.Phase.mayBegin.rawValue: 128
        ]
        let momenta: [NSEvent.Phase.RawValue: Int64] = [
            NSEvent.Phase.began.rawValue: 1, NSEvent.Phase.changed.rawValue: 2,
            NSEvent.Phase.ended.rawValue: 3
        ]
        event.setIntegerValueField(
            .scrollWheelEventScrollPhase, value: phases[phase.rawValue] ?? 0
        )
        event.setIntegerValueField(
            .scrollWheelEventMomentumPhase, value: momenta[momentum.rawValue] ?? 0
        )
        let made = try #require(NSEvent(cgEvent: event))
        try #require(made.phase == phase)
        try #require(made.momentumPhase == momentum)
        return made
    }

    @Test("each notch of a wheel is asked about alone")
    func wheel() throws {
        var scroll = SidewaysScroll()
        #expect(scroll.answer(to: try Self.event(down: 1, .line)) == .turn)
        let sideways = try Self.event(right: 1, .line)
        #expect(scroll.answer(to: sideways) == .leave(sideways))
        #expect(scroll.answer(to: try Self.event(down: -1, .line)) == .turn)
    }

    @Test("a swipe down is turned from its first movement to the end of its momentum")
    func down() throws {
        for start in [try Self.event(phase: .began), try Self.event(down: 3, phase: .began)] {
            var scroll = SidewaysScroll()
            #expect(scroll.answer(to: try Self.event(phase: .mayBegin)) == .wait)
            #expect(scroll.answer(to: start) == (start.scrollingDeltaY == 0 ? .wait : .turn))
            for event in [
                try Self.event(down: 9, right: 1, phase: .changed),
                try Self.event(down: 1, right: 9, phase: .changed),
                try Self.event(phase: .ended),
                try Self.event(right: 2, momentum: .began),
                try Self.event(down: 9, momentum: .changed),
                try Self.event(momentum: .ended)
            ] {
                #expect(scroll.answer(to: event) == .turn)
            }
        }
    }

    /// The start is what AppKit follows a swipe from.
    @Test("a swipe sideways is AppKit's from its start, though that did not move")
    func sideways() throws {
        var scroll = SidewaysScroll()
        let start = try Self.event(phase: .began)
        #expect(scroll.answer(to: try Self.event(phase: .mayBegin)) == .wait)
        #expect(scroll.answer(to: start) == .wait)
        #expect(scroll.answer(to: try Self.event(right: 4, phase: .changed)) == .leave(start))
        for event in [
            try Self.event(down: 9, phase: .changed), try Self.event(phase: .ended),
            try Self.event(down: 9, momentum: .began), try Self.event(momentum: .ended)
        ] {
            #expect(scroll.answer(to: event) == .leave(event))
        }
        let moving = try Self.event(right: 4, phase: .began)
        #expect(scroll.answer(to: moving) == .leave(moving))
    }

    @Test("the next swipe is asked about again, and one that never moved is nobody's")
    func again() throws {
        var scroll = SidewaysScroll()
        #expect(scroll.answer(to: try Self.event(down: 3, phase: .began)) == .turn)
        #expect(scroll.answer(to: try Self.event(phase: .ended)) == .turn)
        #expect(scroll.answer(to: try Self.event(phase: .mayBegin)) == .wait)
        #expect(scroll.answer(to: try Self.event(phase: .cancelled)) == .wait)
        let sideways = try Self.event(right: 3, phase: .began)
        #expect(scroll.answer(to: sideways) == .leave(sideways))
        #expect(scroll.answer(to: try Self.event(down: 3, phase: .began)) == .turn)
    }
}
