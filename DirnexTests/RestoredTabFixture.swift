import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Folders of its own, each holding `one.txt`, `two.txt`, `three.txt` and `sub/nested.txt`. Sorted
/// with folders first, `sub` is the first row, so a cursor anywhere else was put there.
@MainActor
struct RestoredTabFixture {
    let directory: URL
    let key = "restored-tab-\(UUID().uuidString)"

    init(folders: [String]) throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("RestoredTabFixture-\(UUID().uuidString)")
        for folder in folders { try fill(folder) }
    }

    func fill(_ folder: String) throws {
        let url = directory.appendingPathComponent(folder)
        try FileManager.default.createDirectory(
            at: url.appendingPathComponent("sub"),
            withIntermediateDirectories: true
        )
        for name in ["one.txt", "two.txt", "three.txt", "sub/nested.txt"] {
            try Data("x".utf8).write(to: url.appendingPathComponent(name))
        }
    }

    func path(_ folder: String) -> VFSPath {
        .local(directory.appendingPathComponent(folder).path)
    }

    func remove(_ folder: String? = nil) {
        let url = folder.map { directory.appendingPathComponent($0) } ?? directory
        try? FileManager.default.removeItem(at: url)
    }

    /// A tab left on `two.txt` with two files marked.
    func flatTab(_ folder: String) -> PersistedTab {
        PersistedTab(
            path: path(folder), sort: .default, columns: nil,
            cursorPath: "two.txt", cursorOnParent: false, markedPaths: ["one.txt", "three.txt"]
        )
    }

    /// A tree tab left on a file inside its open folder, with that file and one beside it marked.
    func treeTab(_ folder: String) -> PersistedTab {
        PersistedTab(
            path: path(folder), sort: .default, columns: nil, viewMode: .tree,
            expandedPaths: ["sub"],
            cursorPath: "sub/nested.txt", cursorOnParent: false,
            markedPaths: ["one.txt", "sub/nested.txt"]
        )
    }

    /// A tab left on `..`.
    func parentRowTab(_ folder: String) -> PersistedTab {
        PersistedTab(path: path(folder), sort: .default, columns: nil, cursorOnParent: true)
    }

    /// The pane a launch builds from `tabs`, saving into the scratch domain. Its view is not
    /// loaded, so nothing lists until a test asks.
    func launch(_ tabs: [PersistedTab], active: Int = 0) -> PanelViewController {
        let pane = PanelViewController(
            backend: CompositeBackend(local: LocalBackend()),
            restoration: PersistedPane(tabs: tabs, activeIndex: active),
            defaultPath: .local(directory.path),
            restorationKey: key
        )
        pane.tabStateDefaults = TabStateScratch.defaults
        return pane
    }

    /// What a quit writes down for `pane`.
    func quit(_ pane: PanelViewController) throws -> [PersistedTab] {
        pane.persistState()
        return try #require(TabPersistence.load(paneKey: key, from: TabStateScratch.defaults)).tabs
    }

    /// A tree tab at `tree` whose root has listed while `sub`, which it had open, has not, beside a tab
    /// at `other`. It is what a restore leaves when the listing it asked for is dropped: `sub` is open
    /// with nothing under it, and the cursor and a mark wait for `nested.txt`.
    func halfRestoredTree() async throws -> PanelViewController {
        let shown = PersistedTab(path: path("tree"), sort: .default, columns: nil, viewMode: .tree)
        let other = PersistedTab(path: path("other"), sort: .default, columns: nil)
        let pane = launch([shown, other])
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].hasLoaded }
        let tab = pane.tabs[0]
        pane.panel.expand(path("tree").appending("sub"))
        tab.pendingRestoreTreeLoads = 1
        tab.pendingCursorPath = "sub/nested.txt"
        tab.pendingMarkPaths = ["one.txt", "sub/nested.txt"]
        pane.applyPendingRestore(toTab: 0)
        try #require(tab.pendingMarkPaths == ["sub/nested.txt"])
        return pane
    }
}
