import Foundation

/// The share list a connect already has in hand, for the one listing that follows it.
///
/// Connecting to a server *is* listing it: a list is the only thing that says whether the account is
/// let in (PLAN.md §M35). The pane then navigates to the server's root, which lists it again, and
/// each listing is a session of its own (docs/NOTES.md ▸ SMB). So the answer is handed over with the
/// connection, and the first listing uses it instead of asking.
///
/// **It answers once, and only while it is fresh.** Every later listing, a refresh above all, has to
/// ask the server. And a pane that moved on before it listed must not find the old answer waiting
/// when it comes back, which is what the time limit is for.
///
/// A class, since ``SMBServerBackend`` is a value and its copies have to spend the same answer.
final class SMBShareAnswer: @unchecked Sendable {
    /// Far longer than the step from a connect to its listing, and shorter than a walk back.
    static let freshness: Duration = .seconds(5)

    private let lock = NSLock()
    private var shares: [SMBShare]?
    private let expiry: ContinuousClock.Instant

    init(_ shares: [SMBShare], freshFor freshness: Duration = SMBShareAnswer.freshness) {
        self.shares = shares
        expiry = ContinuousClock.now + freshness
    }

    /// The answer, the first time it is asked for in time; `nil` from then on.
    func take() -> [SMBShare]? {
        lock.lock()
        defer { lock.unlock() }
        defer { shares = nil }
        return ContinuousClock.now < expiry ? shares : nil
    }
}
