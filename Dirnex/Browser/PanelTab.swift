import DirnexCore
import Foundation

/// Which *shape* a tab draws its listing in (PLAN.md §M15 Slice 4).
///
/// Per **tab**, not app-wide, so one pane can be a tree while the other stays a list — which is the
/// whole point of comparing two places at once. And **persisted**, unlike the per-tab
/// `isSizeVisualizationEnabled`, which is the precedent this must not copy: size bars are a mode you
/// switch on to answer a question and are done with, while a tab restored into the wrong shape reads
/// as data loss.
///
/// Saved as its raw value. A build that does not know the one it reads, as those before 2026-12-22 do
/// not know `grid` and those before 2026-12-23 `brief`, opens the tab as a list.
enum PanelViewMode: String, CaseIterable {
    case list
    case tree
    /// Tiles with a picture of each file (PLAN.md §M47).
    case grid
    /// Names in columns, filled downwards and scrolled sideways (PLAN.md §M47 Slice 8).
    case brief

    /// Whether several rows share a line, so that `GridPaneView` draws them and not the table. Such a pane
    /// has no columns of its own, for a size bar or anything else.
    var isGridOfRows: Bool { self == .grid || self == .brief }
}

/// One tab within a file pane: everything needed to restore its exact view when the
/// user switches back to it. A `PanelViewController` owns an array of these and renders
/// whichever is active (PLAN.md §M1 "tabs per panel … restored on relaunch").
///
/// The full pane state lives in the value-type `Panel` (directory, cursor, marks, sort,
/// filter) — so a tab is essentially a `Panel` plus the two bits of view state the
/// controller keeps outside it: whether the cursor sits on the synthetic `..` row, and
/// whether this tab's directory has been listed yet (an inactive restored tab loads
/// lazily the first time it becomes active).
@MainActor
final class PanelTab {
    var panel: Panel
    /// This tab's back/forward navigation trail (PLAN.md §M3 "Per-panel history"). Seeded at
    /// the tab's starting directory and grown as navigation records visits; written down with the
    /// tab, so a relaunched tab comes back with the trail it had (`PersistedTab.history`).
    var history: NavigationHistory
    /// How to reconnect to each server this tab's **restored** trail visits, keyed by the server's
    /// backend. A tab knows one endpoint for the place it is in (`pendingConnection`); without these,
    /// ⌘[ back onto a server after a relaunch would find nothing to reconnect with. Empty for a tab
    /// that was not restored, whose trail only holds servers this run has already connected to.
    var trailEndpoints: [VFSBackendID: ServerEndpoint] = [:]
    /// The visible cursor is parked on the `..` row (UI-only; see `PanelViewController`).
    var cursorOnParentRow = false
    /// Set once this tab's directory has been listed. A tab restored from disk starts
    /// `false` so switching to it triggers a fresh load rather than showing an empty list.
    var hasLoaded = false
    /// The cursor and marks to re-apply once a *restored* tab's directory first lists, as paths
    /// relative to the tab's root (the shape `PersistedTab` stores) matched by identity against the
    /// fresh listing, so a file deleted since quit is simply dropped (PLAN.md §M1 "restored on
    /// relaunch"; the identity-not-index rule the cursor already follows across a live refresh).
    /// Seeded from the on-disk `PersistedTab` in `restoredTabs`, and by a walk along the trail from
    /// the spot its folder was left at (`preparePendingRestore`, which also clears them for every
    /// other listing); consumed by `PanelViewController.applyPendingRestore`. All `nil`/`false`
    /// otherwise, which makes the re-apply a no-op.
    var pendingCursorPath: String?
    var pendingCursorOnParent = false
    var pendingMarkPaths: [String]?
    /// How many of a restored *tree's* per-folder listings are still in flight (PLAN.md §M15 Slice
    /// 4). A cursor or a mark inside an expanded folder has no row to anchor on until that folder
    /// has listed, so the pending state above outlives the root's load and is re-applied as each
    /// child lands; this is what says whether another landing is still coming. Zero for a flat list,
    /// which is what makes the restore one-shot there.
    var pendingRestoreTreeLoads = 0
    /// The tree folders to re-open once a *restored* tree tab's directory first lists (PLAN.md §M15
    /// Slice 4), or once a walk along the trail lands, as paths relative to the tab's root — matching
    /// the shape `PersistedTab` stores. Consumed and cleared by `restorePendingTreeExpansion`; `nil`
    /// otherwise, or for a flat list, which makes the re-open a no-op.
    var pendingExpandedPaths: [String]?
    /// Restored tree folders inside an SMB share that is not mounted yet, by share name, waiting for
    /// that share's row to mount before they can be named (`SMBShareMounts`, PLAN.md §M35). Each one
    /// is already counted in ``pendingRestoreTreeLoads``.
    var pendingShareExpansions: [String: [String]] = [:]
    /// This tab's column widths/order, in display order (UI-only, like `cursorOnParentRow`;
    /// see `PanelViewController+Columns`). `nil` until the tab has been given an explicit
    /// layout — restored from disk or inherited from the tab it was spawned from — in which
    /// case the pane falls back to the default columns.
    var columnLayout: [ColumnLayout]?
    /// The shape this tab draws its listing in (PLAN.md §M15), persisted beside `columnLayout` and
    /// inherited by a tab spawned from this one, exactly as the sort and the columns are.
    var viewMode: PanelViewMode = .list
    /// When this tab shows Spotlight results (a `.search` panel), the query and scope that
    /// produced them — retained so "Save Search…" can persist a re-runnable saved search
    /// (PLAN.md §M4). `nil` for a normal directory tab. Session-scoped: a restored tab is never
    /// a results tab (search results aren't persisted), so this is never encoded.
    var searchQuery: FileQuery?
    var searchScope: VFSPath?
    /// The folder ⌥F7 was pressed in, so editing the search can offer it again as "This Folder"
    /// (`SearchPlace`). Only an *everything* search needs it — that scope no longer names a folder —
    /// and a saved search or a tag's search has none. Session-scoped like the pair above.
    var searchOrigin: VFSPath?
    /// The chip label an edit took away: a saved search's name, which stops describing the tab once
    /// its conditions change. Kept so Save Search… offers that name again, and saving under it goes
    /// through the replace confirmation rather than leaving the saved search behind. Session-scoped.
    var titleBeforeEdit: String?
    /// The hits that left this results tab because the app sent them to the Trash or moved them,
    /// keyed by where each one was, so ⌘Z can bring its row back (`SearchSnapshot`). A snapshot
    /// re-lists nothing, so without this an undone delete or move puts the file back and leaves the
    /// row missing. Session-scoped, and emptied whenever the tab's hits are replaced, since it
    /// describes rows of *this* snapshot.
    var departedSearchHits: [VFSPath: FileEntry] = [:]
    /// The Git working tree this tab's directory belongs to, and the snapshot its rows are painted
    /// from (PLAN.md §M6) — both `nil` outside a repository, and the snapshot also `nil` until the
    /// first `git status` lands. UI-only and session-scoped, like `cursorOnParentRow`: they are
    /// derived from the directory on switching to the tab, never persisted. Managed by
    /// `PanelViewController+Git`.
    var gitRepositoryRoot: VFSPath?
    var gitSnapshot: GitStatusSnapshot?
    /// The Finder tags this tab's rows are painted from (PLAN.md §M6), `nil` until the first scan
    /// lands. UI-only and session-scoped like the Git pair above: derived from the directory on
    /// switching to the tab, never persisted. Managed by `PanelViewController+Tags`.
    var tagSnapshot: FinderTagSnapshot?
    /// The cloud sync status this tab's rows are painted from (PLAN.md §M6), `nil` until the first
    /// scan lands — and empty, not `nil`, in the ordinary folder the scan skipped. UI-only and
    /// session-scoped like the pairs above. Managed by `PanelViewController+SyncStatus`.
    var syncSnapshot: CloudSyncSnapshot?
    /// Whether this tab's directory is a cloud directory, read once per directory off the main thread
    /// — `isCloud` is `nil` while the read is in flight. Kept apart from `syncSnapshot` because the
    /// badges can be switched off and Download Now / Remove Download must not go with them. UI-only
    /// and session-scoped like the snapshots above. Managed by `PanelViewController+CloudLocalCopy`.
    var cloudDirectoryReading: (path: VFSPath, isCloud: Bool?)?
    /// Whether this tab shows ncdu-style size bars, and the projection they are drawn from (PLAN.md
    /// §M6). Per tab rather than app-wide because the mode *spends* something to be on — measured,
    /// ~16 s of background walking for one `~` — so it belongs to the tab you pointed at a tree, not
    /// to every tab at once. UI-only and session-scoped like the pairs above; the projection is
    /// rebuilt on every render pass, since both its denominators cover only the rows currently
    /// visible. Managed by `PanelViewController+SizeViz`.
    var isSizeVisualizationEnabled = false
    var sizeVisualization: SizeVisualization?
    /// Whether this tab's folder totals leave out what Git ignores (PLAN.md §M6, the optional slice
    /// of Git awareness). Per tab and session-scoped like the mode above, and for a stronger reason:
    /// it changes what a *number* means, so it must belong to the pane you set it on rather than
    /// silently reinterpreting the size column in every other tab. Managed by
    /// `PanelViewController+SizeViz`.
    var isGitAwareSizesEnabled = false
    /// An explicit chip label overriding the path-derived one — set when a search is saved (or a
    /// saved search is re-run) so a results tab reads as its friendly name ("JMeter search")
    /// rather than the raw query (`"jmeter"`). `nil` for an ordinary tab. Session-scoped like
    /// `searchQuery` (search tabs aren't persisted).
    var customTitle: String?
    /// The sort of the folder a results listing replaced in this tab, which leaving the listing for
    /// a folder lists in again. `nil` for a tab not showing results in place of one.
    ///
    /// A tab carries its sort from folder to folder, and Recents brings its own, newest first with
    /// folders mixed in (`RecentsQuery.resultSort`). Without this, ⌘[ from Recents shown over a folder
    /// would list that folder by date, and every folder after it. Session-scoped like `mergedSources`.
    var sortUnderResults: FileSort?
    /// The order picked for this tab while its rows are still being put in it, and `nil` once they are.
    /// Managed by `PanelViewController+Sort`.
    var requestedSort: RequestedSort?
    /// The real directories a **merged** listing was assembled from — every trash for the Trash
    /// (PLAN.md §M8), the CloudDocs container plus each app library for iCloud Drive (§M9). Empty
    /// for every other kind of tab.
    ///
    /// Held because such a tab has no directory of its own to watch, and yet its contents change
    /// behind the pane's back: trashing a file in Finder must show up in an open Trash tab without
    /// re-clicking the row. The pane watches exactly these, through one FSEvents stream, and
    /// re-gathers when any of them changes. Recorded by the gather that produced the listing, so it
    /// always describes what is actually on screen. Session-scoped like the snapshots above.
    var mergedSources: [VFSPath] = []

    /// Where each expanded **bucket row** in this tab's tree had its children listed from: the
    /// `s3://` root the connection settled on, keyed by the `s3account:` row it hangs under.
    ///
    /// `mergedSources`' shape one level down — the tab's record of where rows on screen were
    /// gathered from, recorded by the gather that produced them. A tree refresh re-reads every
    /// listed directory through the same funnel the expansion used, so without this an open bucket
    /// would be re-*connected* on every file operation: a second billed probe, a Keychain write and
    /// a re-registration, to arrive at the root already recorded here. Session-scoped — a restored
    /// tab has no live connection, and no bucket expansion to restore either.
    var s3BucketRoots: [VFSPath: VFSPath] = [:]

    /// Drop everything that describes *results* rather than a place: the chip label and the query
    /// behind "Save Search…". Called when the tab stops showing a results listing — navigating a
    /// Trash or search tab to a real folder — because those three outlive the listing otherwise,
    /// and a tab sitting in Home still chipped "Trash" is a lie about where the pane is (found
    /// live). Also what a tab reset to Home reaches for when its directory vanishes.
    func clearResultsIdentity() {
        customTitle = nil
        searchQuery = nil
        searchScope = nil
        searchOrigin = nil
        titleBeforeEdit = nil
        departedSearchHits = [:]
        mergedSources = []
        sortUnderResults = nil
    }

    /// The account this **restored** tab has to reconnect before it can list, for a tab that came
    /// back on a connected server (docs/LOCATION-SUPPORT.md ▸ "Session restore and workspaces drop
    /// remote tabs"). `nil` for every local and archive tab, and for one whose connection is
    /// already live.
    ///
    /// Kept after a successful reconnect rather than consumed, and that is deliberate: it costs
    /// nothing (`CompositeBackend.isConnected` short-circuits ahead of it) and it is what the next
    /// `persistState` writes back down for a tab the user never activated — otherwise a session
    /// with five server tabs, of which one was looked at, would come back with one.
    var pendingConnection: ServerEndpoint?

    /// The SMB share a **restored** tab's folder is on, while this session has not mounted it
    /// (`PanelViewController+ShareRestore`). Consumed by the mount, after which `SMBMounter` answers
    /// for the share; until then it is what `persistState` writes back down for a tab nobody opened.
    var awaitedShare: AwaitedShare?

    /// What this tab knows about reconnecting to `backend`: its own pending endpoint when that is the
    /// one, else the one its restored trail carried. `nil` for a backend it has nothing for — which
    /// for a server is a navigation that fails the way it always has, with `serverNotConnected`.
    func endpoint(for backend: VFSBackendID) -> ServerEndpoint? {
        if let pendingConnection, pendingConnection.backendID == backend { return pendingConnection }
        return trailEndpoints[backend]
    }

    /// Why this tab is showing nothing, drawn on the status line until it lists — set only when a
    /// **restored** tab could not be brought back and the app therefore has nobody to tell.
    ///
    /// A restore is a load the app performs on its own schedule, so the load-failure sheet is
    /// withheld for it: nobody is waiting for the answer, and an alert over a window that is still
    /// coming up is the shape docs/NOTES.md calls out as the one to withhold rather than relocate.
    /// The pane is where it can be seen, and it is not transient — a sentence that clears itself
    /// after four seconds would be gone before the window finished opening. Cleared by the load
    /// that succeeds, so re-entering the tab and connecting removes it with nothing to reset.
    var offlineReason: TabOfflineReason?

    /// Whether this tab still has a restored cursor or marks waiting to be anchored.
    var hasPendingRestore: Bool {
        pendingCursorPath != nil || pendingCursorOnParent || pendingMarkPaths != nil
    }

    /// Whether what this tab was restored with still speaks for it, so that it is what gets written
    /// down (`PanelViewController.persistState`): the tab has not listed, or its tree's open folders
    /// are still listing. A tab that has not listed can hold rows all the same, brought in by a refresh
    /// after its first listing failed. Those speak for it once somebody has moved or marked in them.
    var isAwaitingRestore: Bool {
        if hasLoaded { return pendingRestoreTreeLoads > 0 }
        return panel.cursor == 0 && panel.selection.isEmpty
    }

    /// Give up the cursor still waiting to land, because somebody has put it on a row of their own.
    func dropPendingCursor() {
        pendingCursorPath = nil
        pendingCursorOnParent = false
    }

    /// Drop whatever never resolved — a file deleted since quit, or one inside a folder that failed
    /// to list — so a later navigation in this tab starts clean.
    func clearPendingRestore() {
        dropPendingCursor()
        pendingMarkPaths = nil
        pendingShareExpansions = [:]
    }

    init(panel: Panel) {
        self.panel = panel
        history = NavigationHistory(initialPath: panel.path)
    }

    /// A new tab rooted at `path`, inheriting the sort/hidden settings — and, when given,
    /// the column layout — of the tab it was spawned from so a fresh tab matches the pane
    /// you opened it from.
    convenience init(
        path: VFSPath,
        sort: FileSort = .default,
        showHidden: Bool = false,
        columns: [ColumnLayout]? = nil
    ) {
        self.init(panel: Panel(path: path, sort: sort, showHidden: showHidden))
        columnLayout = columns
    }

    /// The short label shown on the tab chip — a saved search's custom name when set, else the
    /// directory name (or the volume name at the backend root, matching the path bar's root crumb).
    ///
    /// Only the *local* root is the volume: at an archive's or an SFTP account's root the path bar
    /// names the archive file / the account, so a bare "Macintosh HD" there contradicted the crumb
    /// trail right below it (`displayName` is the shared answer, and the load-failure sheet's too).
    var title: String {
        if let customTitle, !customTitle.isEmpty { return customTitle }
        return Self.placeName(for: panel.path)
    }

    /// What a tab showing `path` is called, for a place the pane is still opening too.
    static func placeName(for path: VFSPath) -> String {
        if path.isRoot, path.backend == .local { return "Macintosh HD" }
        return path.displayName
    }
}
