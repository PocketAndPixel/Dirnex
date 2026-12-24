import AppKit
import DirnexCore

/// View ▸ Zoom In / Zoom Out / Reset Zoom (⌘+, ⌘−, ⌘0): the Quick View preview while one is up
/// (2026-09-14), and otherwise the tiles of the grid with the keyboard (PLAN.md §M47 Slice 6).
///
/// The window's rather than a pane's, for the reason every Quick View command is: at full size the
/// preview is a sibling of the panes, so a pane-hosted selector finds no target the moment somebody
/// clicks into the document. And the keys are menu key equivalents rather than a key monitor's,
/// because a menu item is what makes them discoverable, rebindable and disabled when they would do
/// nothing — which a monitor would have to re-derive, for the same three facts.
extension BrowserWindowController {
    @objc func zoomInQuickView(_ sender: Any?) {
        zoomTarget?.zoom(.larger)
    }

    @objc func zoomOutQuickView(_ sender: Any?) {
        zoomTarget?.zoom(.smaller)
    }

    @objc func resetQuickViewZoom(_ sender: Any?) {
        zoomTarget?.resetZoom()
    }

    /// The one question the three menu items and their actions all ask.
    func canPerformQuickViewZoom(_ action: Selector?) -> Bool {
        guard let target = zoomTarget else { return false }
        switch action {
        case #selector(zoomInQuickView(_:)): return target.canZoom(.larger)
        case #selector(zoomOutQuickView(_:)): return target.canZoom(.smaller)
        case #selector(resetQuickViewZoom(_:)): return target.canResetZoom
        default: return false
        }
    }

    private var zoomTarget: (any ZoomTarget)? {
        Self.zoomTarget(
            preview: visibleQuickViewSurface,
            isQuickLookUp: Self.isQuickLookUp,
            pane: focusedPanel
        )
    }

    /// A preview comes first, one that cannot zoom too: with a film beside the grid the keys do
    /// nothing, rather than sometimes one thing and sometimes the other. Quick Look's panel zooms by
    /// itself, on keys the menu would otherwise take from it.
    static func zoomTarget(
        preview: QuickViewPreviewView?,
        isQuickLookUp: Bool,
        pane: PanelViewController
    ) -> (any ZoomTarget)? {
        if let preview { return preview }
        return isQuickLookUp ? nil : pane.tileZoom
    }

    /// The surface the user is looking at: the *other* pane's in pane mode — where the preview of the
    /// focused pane's cursor is drawn — and the full-size one otherwise. `nil` with Quick View off.
    var visibleQuickViewSurface: QuickViewPreviewView? {
        let surface: QuickViewPreviewView? = switch quickViewMode {
        case .off: nil
        case .pane: counterpart(of: focusedPanel).quickViewPreview
        case .fullWindow, .fullScreen: activeFullSizePreview
        }
        guard let surface, !surface.isHidden else { return nil }
        return surface
    }
}
