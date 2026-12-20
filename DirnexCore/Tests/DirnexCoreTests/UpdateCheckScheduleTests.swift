import Foundation
import Testing

@testable import DirnexCore

@Suite("UpdateCheckSchedule")
struct UpdateCheckScheduleTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let schedule = UpdateCheckSchedule()

    @Test("the shipping interval is eight hours")
    func defaultIntervalIsEightHours() {
        #expect(UpdateCheckSchedule.defaultInterval == 28800)
        #expect(schedule.interval == 28800)
    }

    @Test("never probed — a fresh install is due immediately")
    func neverProbedIsDue() {
        #expect(schedule.isDue(lastCheck: nil, now: now))
        #expect(schedule.delayUntilNextCheck(lastCheck: nil, now: now) == 0)
    }

    @Test("a probe an instant ago is not due, and waits out the remainder")
    func recentProbeIsNotDue() {
        let lastCheck = now.addingTimeInterval(-60)
        #expect(!schedule.isDue(lastCheck: lastCheck, now: now))
        #expect(schedule.delayUntilNextCheck(lastCheck: lastCheck, now: now) == 28740)
    }

    @Test("exactly one interval elapsed counts as due")
    func exactIntervalIsDue() {
        let lastCheck = now.addingTimeInterval(-28800)
        #expect(schedule.isDue(lastCheck: lastCheck, now: now))
        #expect(schedule.delayUntilNextCheck(lastCheck: lastCheck, now: now) == 0)
    }

    @Test("a long sleep leaves the probe due rather than owing a negative delay")
    func overdueProbeIsDue() {
        // The one-shot timer does not fire while the machine is asleep, so the app comes back with
        // days of elapsed time. The delay must clamp at zero, not go negative.
        let lastCheck = now.addingTimeInterval(-3 * 24 * 60 * 60)
        #expect(schedule.isDue(lastCheck: lastCheck, now: now))
        #expect(schedule.delayUntilNextCheck(lastCheck: lastCheck, now: now) == 0)
    }

    @Test("a last-check in the future is treated as due, not as a lock")
    func futureLastCheckIsDue() {
        // Clock skew (or a defaults value carried over from a machine set ahead) would otherwise
        // hold the schedule shut for the length of the skew, and silently: no probe, no indicator,
        // no error. Being due is the safe direction.
        let lastCheck = now.addingTimeInterval(60 * 60)
        #expect(schedule.isDue(lastCheck: lastCheck, now: now))
        #expect(schedule.delayUntilNextCheck(lastCheck: lastCheck, now: now) == 0)
    }

    @Test("a nonsense interval is floored at a minute so the timer cannot busy-loop")
    func intervalIsFloored() {
        #expect(UpdateCheckSchedule(interval: 0).interval == 60)
        #expect(UpdateCheckSchedule(interval: -5).interval == 60)
        #expect(UpdateCheckSchedule(interval: 120).interval == 120)
    }

    @Test("the delay never exceeds one interval")
    func delayIsBoundedByInterval() {
        let short = UpdateCheckSchedule(interval: 120)
        for offset in stride(from: -300.0, through: 300.0, by: 15) {
            let delay = short.delayUntilNextCheck(
                lastCheck: now.addingTimeInterval(offset),
                now: now
            )
            #expect(delay >= 0)
            #expect(delay <= short.interval)
        }
    }

    // MARK: - After a probe that got no answer

    @Test("a failed probe is tried again after a minute, doubling, capped at the interval")
    func retryWaitDoubles() {
        #expect(UpdateCheckSchedule.firstRetryDelay == 60)
        #expect(schedule.wait(afterFailures: 0) == 28800)
        #expect(schedule.wait(afterFailures: 1) == 60)
        #expect(schedule.wait(afterFailures: 2) == 120)
        #expect(schedule.wait(afterFailures: 3) == 240)
        #expect(schedule.wait(afterFailures: 9) == 15360)
        // 60 × 2^9 = 30720 would pass eight hours: a Mac that stays offline is back on the
        // regular schedule after ten failures.
        #expect(schedule.wait(afterFailures: 10) == 28800)
        #expect(schedule.wait(afterFailures: 1000) == 28800)
        #expect(schedule.wait(afterFailures: .max) == 28800)
    }

    @Test("a negative failure count waits the full interval rather than retrying")
    func negativeFailuresWaitTheInterval() {
        #expect(schedule.wait(afterFailures: -1) == 28800)
    }

    @Test("the launch probe failed at login: the next one comes a minute later, not eight hours")
    func failedLaunchProbeRetriesSoon() {
        // The case this was written for: macOS reopens the app before Wi-Fi is up, the launch
        // probe fails, and the timer is armed from the failure rather than from a check that
        // answered.
        let launch = now
        #expect(schedule.delayUntilNextCheck(lastCheck: launch, failures: 1, now: launch) == 60)
        #expect(!schedule.isDue(lastCheck: launch, failures: 1, now: launch.addingTimeInterval(59)))
        #expect(schedule.isDue(lastCheck: launch, failures: 1, now: launch.addingTimeInterval(60)))
        // The same probe counted as answered waits the full interval: what happened before.
        #expect(schedule.delayUntilNextCheck(lastCheck: launch, failures: 0, now: launch) == 28800)
    }

    @Test("the delay after failures stays within that failure count's wait")
    func retryDelayIsBounded() {
        for failures in 0...12 {
            let wait = schedule.wait(afterFailures: failures)
            for offset in stride(from: -40000.0, through: 40000.0, by: 250) {
                let delay = schedule.delayUntilNextCheck(
                    lastCheck: now.addingTimeInterval(offset),
                    failures: failures,
                    now: now
                )
                #expect(delay >= 0)
                #expect(delay <= wait)
            }
        }
    }

    @Test("after an answer, coming to the front owes a probe only once the interval is over")
    func activationAfterAnswerFollowsInterval() {
        let lastCheck = now.addingTimeInterval(-3600)
        #expect(!schedule.isDueOnActivation(lastCheck: lastCheck, failures: 0, now: now))
        #expect(schedule.isDueOnActivation(
            lastCheck: now.addingTimeInterval(-28800),
            failures: 0,
            now: now
        ))
        #expect(schedule.isDueOnActivation(lastCheck: nil, failures: 0, now: now))
    }

    @Test(
        "after failures, coming to the front probes once a minute has passed, whatever the backoff"
    )
    func activationAfterFailureSkipsBackoff() {
        // Five failures in a row put the timer 16 minutes out; a user who comes back to the app
        // two minutes after the last attempt should not wait out the rest.
        let lastAttempt = now.addingTimeInterval(-120)
        #expect(!schedule.isDue(lastCheck: lastAttempt, failures: 5, now: now))
        #expect(schedule.isDueOnActivation(lastCheck: lastAttempt, failures: 5, now: now))
    }

    @Test("after a failure, switching back within the minute sends nothing")
    func activationWithinMinuteOfFailureWaits() {
        // Someone switching between apps on a Mac that is still offline must not send a request
        // on every switch.
        let lastAttempt = now.addingTimeInterval(-20)
        #expect(!schedule.isDueOnActivation(lastCheck: lastAttempt, failures: 1, now: now))
        #expect(!schedule.isDueOnActivation(lastCheck: lastAttempt, failures: 7, now: now))
    }
}
