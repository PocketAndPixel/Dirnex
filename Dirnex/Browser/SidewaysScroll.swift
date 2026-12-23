import AppKit

/// Whose each scroll event over Brief view is (PLAN.md §M47 Slice 8). Nothing there scrolls down, so a
/// wheel and a swipe up or down are turned sideways, while a swipe that goes sideways by itself is AppKit's.
///
/// **A swipe belongs to one of them from its first movement to the end of its momentum.** AppKit takes all
/// of a gesture once it is handed the start of it: a swipe begun with a still event, as one is when the
/// fingers rest on the trackpad first, went to AppKit and scrolled nothing (seen 2026-12-23). So a start that
/// does not say which way it goes is kept until it does, and handed over then if it is AppKit's.
struct SidewaysScroll {
    enum Answer: Equatable {
        /// Up or down: scroll sideways by it.
        case turn
        /// Hand this event to AppKit, which may be an earlier one.
        case leave(NSEvent)
        /// Nothing yet.
        case wait
    }

    private enum Swipe {
        case undecided(start: NSEvent?)
        case turned
        case left
    }

    private var swipe = Swipe.left

    mutating func answer(to event: NSEvent) -> Answer {
        let isUpOrDown = abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX)
        // A wheel has no beginning and no end.
        if event.phase.isEmpty, event.momentumPhase.isEmpty { return isUpOrDown ? .turn : .leave(
            event
        ) }
        if !event.phase.isDisjoint(with: [.mayBegin, .began]) { swipe = .undecided(start: nil) }
        switch swipe {
        case .turned: return .turn
        case .left: return .leave(event)
        case let .undecided(start):
            if event.scrollingDeltaX == 0, event.scrollingDeltaY == 0 {
                if event.phase.contains(.began) { swipe = .undecided(start: event) }
                return .wait
            }
            swipe = isUpOrDown ? .turned : .left
            return isUpOrDown ? .turn : .leave(start ?? event)
        }
    }
}
