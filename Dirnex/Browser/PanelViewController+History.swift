import AppKit
import DirnexCore

/// Per-panel navigation history (PLAN.md §M3 "Per-panel history (Alt+Down list; Cmd+[ /
/// Cmd+] back/forward)"). Each tab owns a `NavigationHistory` trail; this drives it from the
/// keyboard, menu bar, and Cmd+K palette. The pane owns the actions because the trail is
/// tab-relative — Cmd+[ steps *this* tab back, and the Alt+Down popup lists *this* tab's
/// visited directories. Walking the trail navigates without recording, so back/forward move
/// through history rather than rewriting it (the browser model in `NavigationHistory`).
///
/// A walk moves the trail's position at the press and is over only when its folder lists
/// (`recordVisit` lands it). Until then it can fail, and the two ways it ends early are here: a
/// folder that is gone is forgotten and ⌘[ / ⌘] carry on past it, and anything else puts the trail
/// back on the folder still on screen.
extension PanelViewController {
    // MARK: - Trail state (drives the Back and Forward menu items' enabled state)

    /// Whether ⌘[ / the Back button can step this tab's trail back — or leave a results listing for
    /// the folder it replaced, which is a step back with nothing older on the trail.
    var canGoBack: Bool { trailIndexUnderResults != nil || tabs[activeTabIndex].history.canGoBack }
    /// Whether ⌘] / the Forward button can step this tab's trail forward.
    var canGoForward: Bool { tabs[activeTabIndex].history.canGoForward }

    // MARK: - Commands (dispatched to the focused pane via the responder chain)

    /// ⌘[ — step back to the previously visited directory in this tab's trail.
    ///
    /// Off a results listing shown in place of a folder, back is that folder: a jump to the entry the
    /// trail is still on (`trailIndexUnderResults`), so the pane lands on the row it was left at.
    /// Once that walk is under way, a second ⌘[ steps on past the folder as usual.
    @objc func goBack(_ sender: Any?) {
        let history = tabs[activeTabIndex].history
        let path = if history.walk == nil, let index = trailIndexUnderResults {
            tabs[activeTabIndex].history.jump(to: index)
        } else {
            tabs[activeTabIndex].history.back()
        }
        guard let path else { return }
        navigate(to: path, recordHistory: false)
    }

    /// ⌘] — step forward to the directory you last stepped back from.
    @objc func goForward(_ sender: Any?) {
        guard let path = tabs[activeTabIndex].history.forward() else { return }
        navigate(to: path, recordHistory: false)
    }

    /// ⌥↓ — drop the history trail just under the path bar (TC's Alt+Down), newest at the
    /// top with the current directory check-marked; picking one jumps straight to it.
    @objc func showHistory(_ sender: Any?) {
        let menu = buildHistoryMenu()
        // Drop the menu from the path bar's bottom edge, matching the favorites popup.
        let origin = NSPoint(x: 8, y: pathBar.isFlipped ? pathBar.bounds.maxY : 0)
        menu.popUp(positioning: nil, at: origin, in: pathBar)
    }

    // MARK: - A results listing over a folder

    /// Whether a trail can hold `path`: a place that lists again by path, which a search's or a
    /// merged listing's synthetic path does not, nor a browsed archive's (`navigate`).
    static func trailCanHold(_ path: VFSPath) -> Bool {
        path.backend == .local || path.backend.isRemoteConnection
    }

    /// The folder a results listing shown in place of it stands over in `tab`, or `nil` when the tab
    /// is showing anything else.
    ///
    /// A results listing never enters the trail, so when one replaces a folder (`installResults`) the
    /// trail is still on that folder. That is where ⌘[ goes, rather than one further back, what
    /// leaving the listing any other way steps on from (`navigate`), and where the tab is written
    /// down to come back after a relaunch (`persistState`). A tab that *opened* on results, with ⌘,
    /// holds only their synthetic path and has no folder under them.
    func folderUnderResults(in tab: PanelTab) -> VFSPath? {
        let history = tab.history
        let underneath = history.entries[history.landedIndex]
        guard Self.isResultsListing(tab.panel.path), underneath != tab.panel.path,
              Self.trailCanHold(underneath) else { return nil }
        return underneath
    }

    /// The trail entry of the folder under the active tab's results (`folderUnderResults`).
    var trailIndexUnderResults: Int? {
        let tab = tabs[activeTabIndex]
        return folderUnderResults(in: tab) == nil ? nil : tab.history.landedIndex
    }

    // MARK: - Where the pane was in each folder

    /// Note where the pane is in the folder it is leaving — the cursor's row and the tree folders that
    /// are open — on that folder's entry in the trail, so a walk back puts the pane there again. Called
    /// as the listing that replaces it lands, so a cursor moved while that listing was on its way
    /// counts. A tab that has never listed has no place in its folder to remember.
    func rememberSpot(leaving departed: VFSPath, inTab index: Int) {
        let tab = tabs[index]
        guard tab.hasLoaded else { return }
        let cursor = tab.cursorOnParentRow
            ? nil
            : tab.panel.currentEntry.flatMap { rootRelativePath($0.path, under: departed) }
        let spot = NavigationSpot(
            cursor: cursor,
            cursorOnParent: tab.cursorOnParentRow,
            expanded: persistedExpandedPaths(for: tab) ?? []
        )
        tab.history.remember(spot, leaving: departed)
    }

    /// Decide what the listing landing on `path` re-applies, through the pending state a relaunched
    /// tab's own restore uses (`applyPendingRestore`, `restorePendingTreeExpansion`). A walk along the
    /// trail puts back the spot its entry was left at. A restored tab's first listing keeps what the
    /// relaunch seeded, when it is of the folder the tab was restored at. Any other listing starts
    /// clean, so nothing an earlier landing left unanchored lands on a row of a folder it was never
    /// about.
    ///
    /// `departed` is the folder the tab was at before, which for a tab that has not listed is the one it
    /// was restored at. Until 2026-12-22 its first listing kept the seed whichever folder it was of, so
    /// a tab whose own folder would not list, taken to another one, marked files of the same names there.
    ///
    /// Each landing opens a restore window of its own, so the count of tree listings still to come
    /// starts again at zero: the ones an earlier landing started are stale now, and no longer count
    /// towards closing this one (`performTreeChildLoad`).
    func preparePendingRestore(landingOn path: VFSPath, leaving departed: VFSPath, inTab index: Int) {
        let tab = tabs[index]
        tab.pendingRestoreTreeLoads = 0
        tab.pendingShareExpansions = [:]
        if let spot = tab.history.spot(landingOn: path) {
            tab.pendingCursorPath = spot.cursor
            tab.pendingCursorOnParent = spot.cursorOnParent
            tab.pendingExpandedPaths = spot.expanded.isEmpty ? nil : spot.expanded
            tab.pendingMarkPaths = nil
        } else if tab.hasLoaded || path != departed {
            tab.pendingExpandedPaths = nil
            tab.clearPendingRestore()
        }
    }

    // MARK: - A walk that did not land

    /// The walk's listing failed with `error`. Returns `true` when that is the end of it here — a
    /// gone folder was skipped, by trying the next one or by stopping where the trail runs out — and
    /// `false` when the failure is still to be reported the ordinary way: anything that is not
    /// "gone", or a gone folder picked by name from the ⌥↓ list, whose user is owed the reason.
    ///
    /// Asked only of the tab the walk started in, and only while it is still the one on screen: the
    /// next step is a navigation of the active tab, so a tab switched away from just has its trail
    /// put back and is not walked behind the user's back.
    func settleFailedWalk(after error: Error, inTab index: Int) -> Bool {
        guard tabs.indices.contains(index), let walk = tabs[index].history.walk else { return false }
        let gone = (error as? VFSError)?.meansPlaceIsGone == true
        guard gone, index == activeTabIndex else {
            tabs[index].history.revert()
            host?.panelDidNavigate(self)
            return false
        }
        if let next = tabs[index].history.dropUnreachableTarget() {
            navigate(to: next, recordHistory: false)
            return true
        }
        // Nothing further that way. The trail lost an entry, so write it down now rather than at the
        // next navigation, and re-validate ⌘[ / ⌘], which may just have run out.
        persistState()
        host?.panelDidNavigate(self)
        return walk != .jump
    }

    /// The walk was refused before it could list — no way to reconnect to its server — and the pane
    /// has said why. The trail goes back to the folder on screen.
    func settleRefusedWalk() {
        guard tabs[activeTabIndex].history.walk != nil else { return }
        tabs[activeTabIndex].history.revert()
        host?.panelDidNavigate(self)
    }

    // MARK: - Popup menu

    private func buildHistoryMenu() -> NSMenu {
        let menu = NSMenu()
        let history = tabs[activeTabIndex].history
        // Newest first (most recently visited on top). The trail's own index is carried on
        // each item so a jump lands precisely even though the display order is reversed.
        for index in history.entries.indices.reversed() {
            menu.addItem(
                historyItem(for: history.entries[index], index: index, current: history.currentIndex)
            )
        }
        return menu
    }

    private func historyItem(for path: VFSPath, index: Int, current: Int) -> NSMenuItem {
        let item = NSMenuItem(
            title: path.isRoot ? "Macintosh HD" : path.lastComponent,
            action: #selector(jumpToHistoryEntry(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = index
        item.toolTip = path.path
        // Mark the directory the pane is currently showing.
        item.state = index == current ? .on : .off
        let icon = NSWorkspace.shared.icon(forFile: path.path)
        icon.size = NSSize(width: 16, height: 16)
        item.image = icon
        return item
    }

    // MARK: - Actions

    @objc private func jumpToHistoryEntry(_ sender: NSMenuItem) {
        guard let index = sender.representedObject as? Int,
              let path = tabs[activeTabIndex].history.jump(to: index) else { return }
        navigate(to: path, recordHistory: false)
        focusTable()
    }
}
