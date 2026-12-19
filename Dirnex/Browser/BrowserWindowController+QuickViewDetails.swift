import AppKit

/// The window's half of Quick View's Metadata tab (PLAN.md §M46 ▸ Slice 12): whether its link is there for
/// the file on screen, and where it goes. The window's rather than a pane's, because the ⌃Q surface sits in
/// the covered pane while the file it describes is under the *active* pane's cursor.
extension BrowserWindowController {
    /// What a full-size surface's link does. The ⌃Q surface reaches the same two through its pane's host.
    var quickViewDetailsActions: QuickViewDetailsActions {
        QuickViewDetailsActions(
            offersLink: { [weak self] in self?.quickViewOffersDetailsInfo ?? false },
            follow: { [weak self] in self?.showQuickViewDetailsInfo() }
        )
    }

    var quickViewOffersDetailsInfo: Bool {
        focusedPanel.quickViewDetailsEntry != nil
    }

    func showQuickViewDetailsInfo() {
        focusedPanel.showDetailsAttributes()
    }
}
