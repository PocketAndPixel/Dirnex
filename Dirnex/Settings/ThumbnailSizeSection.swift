import DirnexCore
import SwiftUI

/// Panels ▸ how big the pictures of Grid View are (PLAN.md §M47 Slice 6), beside Row height, which is
/// the list's.
///
/// A menu and not a row of segments: five names are too wide for one in most languages.
struct ThumbnailSizeSection: View {
    @ObservedObject var preferences: AppPreferences

    var body: some View {
        Section {
            SettingsPopUp(
                "Thumbnail size",
                selection: $preferences.tileSize,
                items: GridTileSize.allCases.map { .choice($0.title, $0) }
            )
        } footer: {
            Text(
                """
                How big the pictures are in Grid View (View menu), in every pane and tab. ⌘+ and ⌘− step \
                through the sizes while the active pane is a grid and Quick View is off, and ⌘0 goes back \
                to Medium.
                """
            )
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

extension GridTileSize {
    /// What the menu shows. Keyed by its English text like every other app literal.
    var title: String {
        switch self {
        case .extraSmall:
            String(
                localized: "Extra small",
                comment: "Thumbnail size: the smallest pictures in Grid View"
            )
        case .small:
            String(localized: "Small", comment: "Thumbnail size: small pictures in Grid View")
        case .medium:
            String(localized: "Medium", comment: "Thumbnail size: the default pictures in Grid View")
        case .large:
            String(localized: "Large", comment: "Thumbnail size: large pictures in Grid View")
        case .extraLarge:
            String(
                localized: "Extra large",
                comment: "Thumbnail size: the largest pictures in Grid View"
            )
        }
    }
}
