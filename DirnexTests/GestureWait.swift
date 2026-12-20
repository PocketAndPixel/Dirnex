import Testing

/// Wait for an async gesture, allowing for main-actor delays in the full app suite.
/// A timeout must stop the caller before it uses a result that has not arrived.
/// Check the result before the deadline so a late resume cannot reject work already completed.
/// Sleeping yields the main actor to callbacks; spinning the run loop does not.
@MainActor
func settleUntil(
    within: Duration = .seconds(30),
    sourceLocation: SourceLocation = #_sourceLocation,
    _ predicate: () -> Bool
) async throws {
    let deadline = ContinuousClock.now + within
    while !predicate() {
        try #require(
            ContinuousClock.now < deadline,
            "timed out waiting for the gesture to settle",
            sourceLocation: sourceLocation
        )
        try await Task.sleep(for: .milliseconds(10))
    }
}
