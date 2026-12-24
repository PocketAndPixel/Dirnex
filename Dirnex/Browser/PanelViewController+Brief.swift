import AppKit
import DirnexCore

/// Brief view in a file pane (PLAN.md §M47 Slice 8): names in columns, filled downwards and scrolled
/// sideways. The view that draws it is the grid's, and what a row says of its file is what a tile says
/// (`PanelViewController+Grid`), so all there is here is the command and how wide the names are.
extension PanelViewController {
    /// View ▸ Brief View. Per tab, like Tree View and Grid View, and each turns the others off.
    @objc func toggleBriefView(_ sender: Any?) {
        toggleViewMode(.brief)
    }

    /// What Brief view's rows are measured by now, or `nil` in any other shape. Asked at every reload, so it
    /// follows the folder and the row height.
    ///
    /// Over every name the folder shows and not those a filter leaves, or the columns would move under each
    /// letter typed.
    func briefMetrics() -> BriefMetrics? {
        guard viewMode == .brief else { return nil }
        let showsHidden = panel.model.showHidden
        let names = panel.model.listing.entries.lazy
            .filter { showsHidden || !$0.isHidden }
            .map(\.name)
        return BriefMetrics(
            density: AppPreferences.shared.rowDensity,
            longestName: FileNameRuler.marked.longest(in: names)
        )
    }
}
