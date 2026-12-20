import Foundation
import Sparkle
import Testing

@testable import Dirnex

/// Which ends of a probe count as an answer from the feed (`AppUpdater.checkGotAnswer`). An answer
/// puts the next probe a full interval away; anything else is retried a minute later
/// (`DirnexCore.UpdateCheckSchedule`). The case this exists for: macOS reopens the app at login
/// before the network is up, and the launch probe's failed download must not count as a check.
///
/// The errors are built the way Sparkle builds them (`SUAppcastDriver`, `SPUUpdater`, read in
/// Sparkle 2.9.4's source): its own domain, with the cause under `NSUnderlyingErrorKey`.
@Suite("AppUpdater probe retry")
struct AppUpdaterRetryTests {
    private func sparkleError(_ code: SUError, underlying: (any Error)? = nil) -> NSError {
        var userInfo: [String: Any] = [:]
        if let underlying { userInfo[NSUnderlyingErrorKey] = underlying }
        return NSError(domain: SUSparkleErrorDomain, code: Int(code.rawValue), userInfo: userInfo)
    }

    @Test("a found update ends the probe with no error, which is an answer")
    func foundUpdateIsAnswer() {
        #expect(AppUpdater.checkGotAnswer(nil))
    }

    @Test("no update found is an answer")
    func noUpdateIsAnswer() {
        #expect(AppUpdater.checkGotAnswer(sparkleError(.noUpdateError)))
    }

    @Test("the license's hold-back is an answer: the feed was read")
    func heldBackIsAnswer() {
        #expect(AppUpdater.checkGotAnswer(AppUpdater.heldBack))
    }

    @Test("a feed that could not be downloaded is no answer")
    func downloadFailureIsNoAnswer() {
        // What the launch probe ends with when Wi-Fi has not joined yet.
        let offline = URLError(.notConnectedToInternet)
        #expect(!AppUpdater.checkGotAnswer(sparkleError(.downloadError, underlying: offline)))
        let noHost = URLError(.cannotFindHost)
        #expect(!AppUpdater.checkGotAnswer(sparkleError(.downloadError, underlying: noHost)))
    }

    @Test("a page that is not the feed, or a feed that fails its signature, is no answer")
    func unreadableFeedIsNoAnswer() {
        // A Wi-Fi login page served in place of the appcast fails to parse.
        #expect(!AppUpdater.checkGotAnswer(sparkleError(.appcastParseError)))
        #expect(!AppUpdater.checkGotAnswer(sparkleError(.appcastError)))
    }

    @Test("an error from outside Sparkle is no answer, whatever its code")
    func foreignErrorIsNoAnswer() {
        #expect(!AppUpdater.checkGotAnswer(URLError(.timedOut)))
        // Same number as SUNoUpdateError, other domain: the code alone must not pass.
        let lookalike = NSError(
            domain: NSCocoaErrorDomain,
            code: Int(SUError.noUpdateError.rawValue)
        )
        #expect(!AppUpdater.checkGotAnswer(lookalike))
    }
}
