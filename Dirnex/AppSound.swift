import AppKit

/// The sounds the app makes on its own, and the one switch that keeps the app test host quiet.
///
/// The test suite refuses keys and plays media on purpose, and every refusal beeped and every test
/// tone played on the Mac running it. Measured 2026-12-06 from the system log, where
/// `systemsoundserverd` writes one "Incoming Request" line per alert sound with the client's PID: two
/// suites alone (Merge window, Compare window edits) beeped five times.
///
/// The alert volume cannot be lowered for one process: the client reads `com.apple.sound.beep.volume`
/// from the global preferences file itself, not through the app's argument domain (the same log). So
/// the silence lives here: ``beep()`` instead of `NSSound.beep()`, and ``isMuted`` on each player.
enum AppSound {
    /// True in the app test host, where nothing is played aloud.
    static let isMuted = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// The alert sound for a refused key or command: `NSSound.beep()`, except in the test host.
    static func beep() {
        guard !isMuted else { return }
        NSSound.beep()
    }
}
