import AppKit
import DirnexCore

/// Per-pane tabs (PLAN.md §M1 "tabs per panel: new/close/reorder, restored on
/// relaunch"). A pane owns an array of `PanelTab`s and renders the active one; all of
/// the add/close/select/reorder plumbing — plus the `TabBarView` delegate and the
/// menu actions that drive it from the keyboard — lives here to keep the controller
/// proper focused on a single directory. Writing those tabs to disk and bringing them
/// back is the neighboring concern, in `PanelViewController+Restore`.
extension PanelViewController {
    // MARK: - Activation

    /// Show whichever tab is active. A tab that has never been listed (fresh, or just
    /// restored from disk) is loaded from scratch; a tab we're returning to renders its
    /// stored cursor/marks/filter instantly, then refreshes in the background so it is
    /// current after having been unwatched while inactive.
    ///
    /// `unasked` is passed only by `viewDidLoad`, which is the one activation nobody performed: it
    /// travels to `navigate`, where it decides whether a restored server tab may open its connection
    /// and whether a failed listing is worth an alert. Every other caller here is a gesture — opening,
    /// closing or switching a tab, or applying a workspace — so a tab that came back disconnected
    /// connects the moment somebody switches to it.
    func activateTab(unasked: Bool = false) {
        // The one funnel every tab change goes through — switching, closing, restoring — so a
        // server-side size walk started in the tab being left is abandoned here rather than at each
        // caller (PLAN.md §M21 Slice 11). Harmless on the first activation, when nothing is in
        // flight.
        cancelUnwatchedDirectorySizeWalks()
        // So is a listing the tab being left was still waiting for. A tab on this disk re-lists below
        // and dropped it that way, but an archive, a server or a results tab re-lists nothing, and
        // the late rows landed on it, under the wrong path.
        loadToken += 1
        applyColumnLayout(for: tabs[activeTabIndex])
        refreshTabBar()
        if tabs[activeTabIndex].hasLoaded {
            // The tab's `Panel` value already carries its tree, if any; this keeps `panel.tree` in
            // agreement with the tab's `viewMode` (idempotent) before the render (PLAN.md §M15).
            applyViewMode()
            reloadEverything()
            refreshActiveDirectory()
            // That re-reads the folders a tree has listed. The ones still listing when the tab was left
            // lost their listing with its token, and are asked for again.
            resumeDroppedTreeLoads()
            // The tab renders its own stored Git state immediately (it is per-tab, like the cursor);
            // this re-points the pane's single repository watcher at it and refreshes what may have
            // gone stale while the tab was inactive. A fresh tab gets both from `navigate`.
            updateGitStatus()
            updateTagStatus()
            updateSyncStatus()
            // Same reasoning, and the mode is per tab: switching to a tab that had bars on must
            // re-queue the walks that were abandoned when it went inactive, while a tab that had
            // them off must not inherit the outgoing tab's column.
            updateSizeVisualization()
        } else {
            // Not listed yet. The rows on screen are still the tab that was showing, and a server's
            // listing takes a second or more, so a server opened in a new tab sat under the
            // previous tab's files and path until its own arrived (reported 2026-11-19). It draws
            // itself, empty, until then. Not when the table already shows its folder, as after ⌘T,
            // where the same rows are right and an empty pane would only flash, and not at the
            // pane's first activation, when nothing has been drawn that could be stale.
            // A tab of the other shape draws itself either way, since its view shows no rows of this
            // folder yet.
            let hasNewSurface = installSurface()
            if let renderedPath, hasNewSurface || renderedPath != panel.path { reloadEverything() }
            navigate(to: panel.path, unasked: unasked)
        }
        // Re-point the remote poll at whichever tab is now on screen. It cannot ride
        // `refreshActiveDirectory` the way the FSEvents watcher does: that returns early for exactly
        // the tabs this is for — a remote list tab falls out at its `.local` guard, and a remote tree
        // tab is served by `startWatchingTree` rather than by `startPaneWatcher`. So switching to a
        // server tab would leave the loop armed for the tab you *left*, where its own path guard
        // ends it, and nothing would poll again until the next navigation. Here instead, beside the
        // size-walk cancellation, because this is the one funnel every tab change goes through.
        updateRemoteRefreshSchedule()
        // The switched-to tab has a folder of its own, which the terminal drawer follows.
        host?.panelDidNavigate(self)
    }

    /// Re-list the active tab's directory without moving the cursor or scroll position —
    /// the tab may have gone stale while inactive (nothing watches an inactive tab). A virtual
    /// results tab has no directory to re-list; its snapshot stands until the tab is closed.
    private func refreshActiveDirectory() {
        // A search tab's snapshot stands, except for hits that left it by a delete or a move: ⌘Z
        // refreshes only the tabs on screen, so one undone while this tab sat in the background
        // comes back here.
        reconcileDepartedSearchHits()
        // A tree tab re-lists every level it holds and re-arms its multi-path watcher — the flat
        // re-list below would refresh only the root and leave expanded children stale (PLAN.md §M15).
        if panel.isTree {
            startWatchingTree(force: true)
            refreshTree()
            return
        }
        guard panel.path.backend == .local else {
            // A *merged* listing is the exception: it is a live view of real directories, not a
            // snapshot of a question, and the pane's single watcher followed whichever tab was
            // active — so anything trashed (or added to iCloud Drive) while this tab sat in the
            // background went unseen. Re-gather, which also re-establishes the watch.
            if !mergedSources.isEmpty { refreshCurrentDirectory() }
            return
        }
        loadToken += 1
        let token = loadToken
        let path = panel.path
        let index = activeTabIndex
        startWatching(path)
        // Off-main sort (PLAN.md §M7 perf pass): re-activating a stale 100k tab must not re-sort on
        // the main actor. `installSortedModel` re-applies the live filter and any in-flight total.
        let sort = currentSort
        let showHidden = panel.model.showHidden
        let sizes = panel.model.directorySizes
        Task {
            guard let model = await refreshedModel(
                at: path, sort: sort, showHidden: showHidden, sizes: sizes, token: token
            ) else { return }
            guard token == loadToken, panel.path == path, activeTabIndex == index else { return }
            reconcileCursorFromTable()
            installSortedModel(model)
            tabs[index].hasLoaded = true
            renderRefresh()
        }
    }

    /// Rebuild the tab strip from the current tab list.
    func refreshTabBar() {
        // Read once for the whole strip. Both are answered without asking any file system, so a
        // share that has stopped answering cannot stall a tab switch (`LocationSource.of`).
        let mounts = MountTable.current()
        let vaults = VaultMounts.shared.mountPoints
        let items = tabs.map { tab in
            let source = LocationSource.of(tab.panel.path, mounts: mounts, vaultMountPoints: vaults)
            return TabBarView.Item(
                title: tab.title,
                symbolName: SidebarPlacePresentation.symbolName(for: source)
            )
        }
        tabBar.setTabs(items, activeIndex: activeTabIndex)
        tabBar.isActivePane = isActivePanel
    }

    // MARK: - Operations

    /// Open `path` in a fresh tab beside the active one, inheriting this pane's sort/hidden and
    /// column layout so it matches the pane it lands in. Used to land a folder opened from a
    /// search-results tab into a real directory tab (in the other pane, or this one when there's
    /// no counterpart) without disturbing the results — see `PanelViewController+Navigation`.
    ///
    /// `activate` switches to the new tab (loading it) when `true`; when `false` the tab is
    /// inserted in the background and the currently shown tab (e.g. the search results) stays put.
    ///
    /// `pendingConnection` is what the tab has to reconnect before it can list — a pin on a server
    /// account opened from the sidebar with ⌘. It is set on the new tab before anything loads it,
    /// because the load is where it is read (`canListAfterReconnecting`); recorded afterwards, it
    /// would land on the tab the user was leaving.
    func openInNewTab(
        _ path: VFSPath,
        activate: Bool = true,
        pendingConnection: ServerEndpoint? = nil
    ) {
        captureColumnLayout()
        let tab = PanelTab(
            path: path,
            sort: currentSort,
            // The app-wide toggle, not this pane's model: the caller is typically a results tab,
            // which forces hidden files on, and a real directory must not inherit that.
            showHidden: AppPreferences.shared.showHidden,
            columns: tabs[activeTabIndex].columnLayout
        )
        tab.viewMode = tabs[activeTabIndex].viewMode
        tab.pendingConnection = pendingConnection
        tabs.insert(tab, at: activeTabIndex + 1)
        if activate {
            activeTabIndex += 1
            activateTab()
        } else {
            refreshTabBar()
        }
        persistState()
    }

    /// Show `path` in the active tab, or — for a sidebar place picked with ⌘ — in a new tab beside
    /// it, leaving the active one where it was. A saved server lands here too, once it connects.
    ///
    /// `focus` lands the cursor on that row when the path opens in place: the bucket a walk up out
    /// of it came from. A new tab opens at the top, since nothing that asks for one is returning.
    func navigate(to path: VFSPath, focus child: VFSPath? = nil, inNewTab: Bool) {
        if inNewTab {
            openInNewTab(path)
        } else {
            navigate(to: path, focus: child)
        }
    }

    /// Open a new tab beside the current one, showing the same directory and inheriting
    /// its sort/hidden settings (Cmd+T / the tab strip's `+`).
    func addTab() {
        // Snapshot the current tab's live column geometry first, so the new tab inherits
        // exactly what's on screen (matching the sort/hidden inheritance below).
        captureColumnLayout()
        let currentTab = tabs[activeTabIndex]
        let tab = newTab(basedOn: currentTab)
        tab.columnLayout = currentTab.columnLayout
        // Inherited alongside the sort, hidden files and the columns: a fresh tab matches the pane
        // you opened it from, in shape as much as in everything else (PLAN.md §M15).
        tab.viewMode = currentTab.viewMode
        tabs.insert(tab, at: activeTabIndex + 1)
        activeTabIndex += 1
        activateTab()
        persistState()
    }

    /// Build the tab `+` opens. Normally a fresh tab at the same directory (loaded on activate).
    /// A **search-results** tab has no real directory — cloning its virtual `search:` path would
    /// make `activateTab` navigate a backend nothing can list ("No backend can handle search:/…"),
    /// so instead duplicate the results snapshot (marked already-loaded, carrying the query) so
    /// `+` just opens another view of the same hits with no error.
    private func newTab(basedOn currentTab: PanelTab) -> PanelTab {
        guard isResultsListing else {
            return PanelTab(
                path: panel.path,
                sort: currentSort,
                showHidden: panel.model.showHidden
            )
        }
        let duplicate = PanelTab(panel: panel) // `panel` is a value type → an independent copy
        duplicate.hasLoaded = true
        duplicate.searchQuery = currentTab.searchQuery
        duplicate.searchScope = currentTab.searchScope
        duplicate.searchOrigin = currentTab.searchOrigin
        duplicate.customTitle = currentTab.customTitle
        duplicate.titleBeforeEdit = currentTab.titleBeforeEdit
        duplicate.departedSearchHits = currentTab.departedSearchHits
        return duplicate
    }

    func selectTab(at index: Int) {
        guard index >= 0, index < tabs.count, index != activeTabIndex else { return }
        activeTabIndex = index
        activateTab()
        persistState()
    }

    /// Show the tab `offset` places along (⇧⌘[ and ⇧⌘]), going on past either end of this strip into
    /// the other pane, which takes the focus so the next step carries on from there. Both strips make
    /// one ring (`TabList.tabToShow`), so stepping the same way visits every tab in the window.
    func showTab(by offset: Int) {
        let other = host?.panelCounterpart(of: self)
        let list = TabList(tabs: tabs, activeIndex: activeTabIndex)
        switch list.tabToShow(by: offset, otherPaneTabCount: other?.tabs.count ?? 0) {
        case let .here(index):
            selectTab(at: index)
        case let .otherPane(index):
            guard let other else { return }
            other.selectTab(at: index)
            other.focusTable()
        case .current:
            break
        }
    }

    // MARK: - Volume recovery

    /// A volume was unmounted (ejected from the sidebar, in Finder, or via `diskutil`). Any tab
    /// still pointing inside it now shows a stale, unusable listing, so redirect it to Home. The
    /// active tab re-navigates (re-listing Home and refreshing the chrome); a background tab is
    /// reset to a fresh, not-yet-loaded Home so it loads cleanly the next time it's shown.
    /// Reports whether any tab was affected.
    @discardableResult
    func recoverIfBrowsing(unmountedVolumeAt mountPoint: VFSPath) -> Bool {
        let home = VFSPath.local(NSHomeDirectory())
        var activeNavigated = false
        var changed = false
        for (index, tab) in tabs.enumerated()
            where tab.panel.path.isSelfOrDescendant(of: mountPoint) {
            changed = true
            if index == activeTabIndex {
                navigate(to: home)
                activeNavigated = true
            } else {
                reset(tab, to: home)
            }
        }
        guard changed else { return false }
        // `navigate` refreshes the tab strip and persists on its own; only do it here when the
        // active tab stayed put and merely background tabs were reset.
        if !activeNavigated {
            refreshTabBar()
            persistState()
        }
        return true
    }

    /// Point a background tab back at `path`, discarding the state it held for the vanished
    /// directory so it loads afresh the next time it's activated.
    private func reset(_ tab: PanelTab, to path: VFSPath) {
        tab.panel = Panel(
            path: path,
            sort: tab.panel.model.sort,
            // A results tab being reset forces hidden files on; Home takes the app-wide toggle.
            showHidden: AppPreferences.shared.showHidden
        )
        tab.history = NavigationHistory(initialPath: path)
        tab.hasLoaded = false
        tab.cursorOnParentRow = false
        tab.clearResultsIdentity()
        // What it was restored with was about the folder that has gone, and would be written down
        // against this one, and opened, marked and landed on here.
        tab.pendingRestoreTreeLoads = 0
        tab.pendingExpandedPaths = nil
        tab.clearPendingRestore()
    }

    /// Close the tab at `index`. The last tab is never closed here (the caller closes the
    /// window instead, matching macOS Cmd+W), so this reports whether one was removed. The window
    /// keeps the tab that closed, so ⇧⌘T can bring it back (`BrowserWindowController+ClosedTabs`).
    @discardableResult
    func closeTab(at index: Int) -> Bool {
        let wasShowing = index == activeTabIndex
        // The live column widths of the tab on screen are only copied into it on a tab change, and
        // closing it is one: it should come back the width it went.
        if wasShowing { captureColumnLayout() }
        guard let closed = updateTabList({ $0.remove(at: index) }) else { return false }
        // A listing still in flight was asked for the tab that just closed; landing on the tab that
        // takes over, it would put one folder's rows under another folder's path. Only then: one
        // for the tab still on screen is still wanted.
        if wasShowing { loadToken += 1 }
        // …and a walk along its trail that had not landed never will, so the trail is put back on
        // the folder the tab was showing, which is where it reopens.
        closed.history.revert()
        activateTab()
        persistState()
        host?.panelDidCloseTab(closed, at: index, in: self)
        return true
    }

    /// Reorder a tab by dropping it into `slot`, a gap between tabs (`TabSlot`), keeping the same
    /// tab active across the move. A drop that leaves the tab where it was changes nothing.
    func moveTab(from source: Int, toSlot slot: Int) {
        guard updateTabList({ $0.move(from: source, toSlot: slot) }) else { return }
        refreshTabBar()
        persistState()
    }

    /// Apply `change` to this pane's tabs through `TabList`, which owns where a tab lands and which
    /// tab shows afterwards, and hand back what `change` returned. The tabs are stored as a plain
    /// array and an index because every `panel` read goes through them; this is the one place they
    /// are rearranged.
    func updateTabList<Result>(_ change: (inout TabList<PanelTab>) -> Result) -> Result {
        var list = TabList(tabs: tabs, activeIndex: activeTabIndex)
        let result = change(&list)
        tabs = list.tabs
        activeTabIndex = list.activeIndex
        return result
    }

    // MARK: - Menu actions (dispatched to the focused pane via the responder chain)

    @objc func newTab(_ sender: Any?) {
        addTab()
    }

    @objc func closeCurrentTab(_ sender: Any?) {
        // Closing the final tab closes the window, the standard macOS Cmd+W behavior.
        if !closeTab(at: activeTabIndex) {
            view.window?.performClose(sender)
        }
    }

    @objc func showNextTab(_ sender: Any?) {
        showTab(by: 1)
    }

    @objc func showPreviousTab(_ sender: Any?) {
        showTab(by: -1)
    }
}

// MARK: - TabBarViewDelegate

extension PanelViewController: TabBarViewDelegate {
    func tabBar(_ bar: TabBarView, didSelectTabAt index: Int) {
        selectTab(at: index)
        focusTable()
    }

    func tabBar(_ bar: TabBarView, didCloseTabAt index: Int) {
        closeTab(at: index)
        focusTable()
    }

    func tabBar(_ bar: TabBarView, didMoveTabFrom source: Int, toSlot slot: Int) {
        moveTab(from: source, toSlot: slot)
    }

    func tabBar(
        _ bar: TabBarView,
        didReceiveTabAt index: Int,
        from source: TabBarView,
        atSlot slot: Int
    ) {
        guard let sourcePane = source.delegate as? PanelViewController else { return }
        sourcePane.handOverTab(at: index, to: self, atSlot: slot)
    }

    func tabBar(_ bar: TabBarView, didRequestOtherPanelForTabAt index: Int) {
        moveTabToOtherPanel(at: index)
    }

    func tabBarDidRequestNewTab(_ bar: TabBarView) {
        addTab()
        focusTable()
    }
}
