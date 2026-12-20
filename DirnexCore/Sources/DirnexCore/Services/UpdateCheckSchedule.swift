import Foundation

/// When the background update probe is allowed to run (PLAN.md §M7 "Sparkle 2 updates").
///
/// Sparkle's own scheduler is deliberately not what drives Dirnex's titlebar indicator. Its
/// automatic checks are gated behind the first-run permission prompt — answer that prompt "no"
/// once and `SUEnableAutomaticChecks` is `0` forever, so no scheduled check ever runs and
/// `AppUpdater.availability` stays `.none` no matter how many releases ship. The app instead runs
/// its own silent `checkForUpdateInformation()` probe, which shows no UI at all and only lights the
/// indicator; this type owns the "is it time yet" half of that.
///
/// A value type in `DirnexCore` rather than a timer interval buried in the app, for the same reason
/// as `UpdateAvailability`: the arithmetic is the part that can be wrong — a clock that moved
/// backwards must not wedge the schedule shut, and a delay must never come back negative or zero
/// and spin the runloop — so it is unit-tested and the app is left holding a `Timer`.
///
/// **A probe that got no answer is tried again soon, not a full interval later.** When macOS reopens
/// the app at login it often does so before the network is up, so the launch probe fails, and a
/// failure counted as a check left the indicator dark for eight hours while a quit and relaunch lit
/// it at once (reported 2026-12-20). `failures` is how many probes in a row ended without an answer:
/// a minute after the first, doubling after each one after that, never more than `interval`.
public struct UpdateCheckSchedule: Sendable, Equatable {
    /// Eight hours: three probes a day, which keeps a fresh release visible within one working
    /// session without making the app a poller. The launch probe is unconditional, so a relaunch
    /// always refreshes the indicator regardless of this interval.
    public static let defaultInterval: TimeInterval = 8 * 60 * 60

    /// The wait before trying again after a probe that got no answer, the first time. A minute is
    /// long enough for Wi-Fi to join after a login and short enough that the user hasn't settled in.
    public static let firstRetryDelay: TimeInterval = 60

    /// The gap between probes. Floored at a minute so a nonsense value cannot turn the timer into a
    /// busy loop against the network.
    public let interval: TimeInterval

    public init(interval: TimeInterval = Self.defaultInterval) {
        self.interval = max(60, interval)
    }

    /// The wait after a probe, given how many probes in a row ended without an answer. None waits a
    /// full `interval`; otherwise a minute, doubled for each failure after the first, and never more
    /// than `interval`, so a Mac that stays offline settles back into the regular schedule.
    public func wait(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return interval }
        // 2^20 minutes is far past any interval, and the cap keeps the power finite.
        let doublings = Double(min(failures - 1, 20))
        return min(interval, Self.firstRetryDelay * pow(2, doublings))
    }

    /// Whether a probe is owed. `nil` — never probed on this install — counts as owed, as does a
    /// `lastCheck` in the future: a clock that jumped forward and back (or a defaults value written
    /// by a machine in another timezone's idea of "now") would otherwise hold the schedule shut for
    /// however long the skew lasted, and the failure would be silent in the quiet direction.
    public func isDue(lastCheck: Date?, failures: Int = 0, now: Date) -> Bool {
        guard let lastCheck else { return true }
        let elapsed = now.timeIntervalSince(lastCheck)
        return elapsed < 0 || elapsed >= wait(afterFailures: failures)
    }

    /// How long to wait before the next probe. Always in `0...wait(afterFailures:)`: zero when one
    /// is already owed, and never more than the full wait even if `lastCheck` sits in the future.
    public func delayUntilNextCheck(
        lastCheck: Date?,
        failures: Int = 0,
        now: Date
    ) -> TimeInterval {
        guard !isDue(lastCheck: lastCheck, failures: failures, now: now), let lastCheck else {
            return 0
        }
        let wait = wait(afterFailures: failures)
        return min(wait, wait - now.timeIntervalSince(lastCheck))
    }

    /// Whether the app coming to the front owes a probe. After an answer, only once the regular
    /// interval is over. After a failure, once the first retry's minute has passed, however far the
    /// doubling has pushed the timer: a user who opens the lid somewhere with a network gets a
    /// current answer then, not when the backoff comes round. The minute keeps a user switching
    /// between apps on a Mac that is still offline from sending a request on every switch.
    public func isDueOnActivation(lastCheck: Date?, failures: Int, now: Date) -> Bool {
        isDue(lastCheck: lastCheck, failures: min(failures, 1), now: now)
    }
}
