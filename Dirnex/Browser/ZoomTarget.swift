import AppKit
import DirnexCore

/// What ⌘+, ⌘− and ⌘0 act on: the preview in Quick View, or the tiles of a grid
/// (`BrowserWindowController+QuickViewZoom` picks which).
@MainActor
protocol ZoomTarget {
    func canZoom(_ direction: QuickViewZoom.Direction) -> Bool
    func zoom(_ direction: QuickViewZoom.Direction)
    var canResetZoom: Bool { get }
    func resetZoom()
}

extension QuickViewPreviewView: ZoomTarget {}

/// The size of the grid's tiles, one step at a time (PLAN.md §M47 Slice 6). Every pane follows the
/// preference this writes.
struct TileZoom: ZoomTarget {
    let preferences: AppPreferences

    func canZoom(_ direction: QuickViewZoom.Direction) -> Bool {
        preferences.tileSize.next(direction) != nil
    }

    func zoom(_ direction: QuickViewZoom.Direction) {
        if let size = preferences.tileSize.next(direction) { preferences.tileSize = size }
    }

    var canResetZoom: Bool { preferences.tileSize != .standard }

    func resetZoom() {
        preferences.tileSize = .standard
    }
}
