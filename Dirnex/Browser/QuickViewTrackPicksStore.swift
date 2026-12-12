import DirnexCore
import Foundation

/// The sound and the subtitles last picked in Quick View, remembered from one movie to the next and
/// across launches (PLAN.md §M45 ▸ Slice 9).
///
/// One object for the app rather than a value on each player, since each Quick View size and each pane
/// has a player of its own, and a pick made in one is meant for the next movie wherever it opens.
///
/// **`defaults` is nil for a player nobody gave the app's**, which then remembers for as long as it lives
/// and reads and writes nothing. The test target's `UserDefaults.standard` is the developer's own
/// (docs/NOTES.md ▸ Testing), where a language picked in the real app would change what a test's movie
/// opens on.
@MainActor
final class QuickViewTrackPicksStore {
    /// The app's own, which the window hands every preview.
    static let standard = QuickViewTrackPicksStore(defaults: .standard)

    static let key = "Dirnex.quickView.trackPicks"

    private let defaults: UserDefaults?

    /// Saved as plain strings (`MediaTrackPicks.stored`), and the key is left out while nothing has been
    /// picked.
    var picks: MediaTrackPicks {
        didSet {
            guard picks != oldValue else { return }
            defaults?.set(picks.stored, forKey: Self.key)
        }
    }

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        picks = MediaTrackPicks(
            stored: defaults?.dictionary(forKey: Self.key) as? [String: String] ?? [:]
        )
    }
}
