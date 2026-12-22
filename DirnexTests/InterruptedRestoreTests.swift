import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// A restore that did not get to finish: the tab was taken to another folder before its own had listed,
/// or it was left while its tree's open folders were still listing.
///
/// What a tab was restored with belongs to the folder it was restored at. Until 2026-12-22 the first
/// folder to list took it, whichever that was, so marks landed on files of the same name elsewhere. And
/// a tree left halfway came back with folders open and nothing under them, since the listings it had
/// asked for were dropped and nothing asked again.
@Suite("Interrupted restore")
@MainActor
struct InterruptedRestoreTests {
    private typealias Fixture = RestoredTabFixture

    private func markedNames(in pane: PanelViewController) -> Set<String> {
        Set(pane.panel.selectedEntries.map(\.name))
    }

    private func rowNames(in pane: PanelViewController) -> [String] {
        pane.panel.tree?.rows.map(\.entry.name) ?? []
    }

    // MARK: - Taken to another folder before its own listed

    /// `tab`, restored at `gone`, which is not there any more, once its pane has said so.
    private func unlistedPane(_ fixture: Fixture, _ tab: PersistedTab) async throws -> PanelViewController {
        let pane = fixture.launch([tab])
        fixture.remove("gone")
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].offlineReason != nil }
        return pane
    }

    @Test("a tab taken elsewhere before it listed marks nothing there")
    func takenElsewhere() async throws {
        let fixture = try Fixture(folders: ["gone", "elsewhere"])
        defer { fixture.remove() }
        let pane = try await unlistedPane(fixture, fixture.flatTab("gone"))

        pane.navigate(to: fixture.path("elsewhere"))
        try await settleUntil { pane.tabs[0].hasLoaded }

        #expect(pane.panel.currentEntry?.name == "sub")
        #expect(markedNames(in: pane).isEmpty)
        let saved = try #require(try fixture.quit(pane).first)
        #expect(saved.cursorPath == "sub")
        #expect(saved.markedPaths == nil)
    }

    @Test("a tree taken elsewhere before it listed opens nothing there")
    func treeTakenElsewhere() async throws {
        let fixture = try Fixture(folders: ["gone", "elsewhere"])
        defer { fixture.remove() }
        let pane = try await unlistedPane(fixture, fixture.treeTab("gone"))

        pane.navigate(to: fixture.path("elsewhere"))
        try await settleUntil { pane.tabs[0].hasLoaded }

        #expect(pane.panel.tree?.expanded.isEmpty == true)
        #expect(markedNames(in: pane).isEmpty)
        #expect(!pane.tabs[0].hasPendingRestore)
    }

    @Test("a folder that lists at the second try still gets its cursor and marks back")
    func ownFolderAtTheSecondTry() async throws {
        let fixture = try Fixture(folders: ["gone"])
        defer { fixture.remove() }
        let pane = try await unlistedPane(fixture, fixture.flatTab("gone"))

        try fixture.fill("gone")
        pane.navigate(to: fixture.path("gone"))
        try await settleUntil { pane.tabs[0].hasLoaded }

        #expect(pane.panel.currentEntry?.name == "two.txt")
        #expect(markedNames(in: pane) == ["one.txt", "three.txt"])
    }

    // MARK: - Left while its open folders were listing

    @Test("a tree left halfway finishes its restore when it is shown again")
    func leftHalfway() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        pane.selectTab(at: 1)
        pane.selectTab(at: 0)

        try await settleUntil { pane.panel.currentEntry?.name == "nested.txt" }
        #expect(markedNames(in: pane) == ["one.txt", "nested.txt"])
        try await settleUntil { pane.tabs[0].pendingRestoreTreeLoads == 0 }
        #expect(!pane.tabs[0].hasPendingRestore)
    }

    @Test("a cursor moved before the tab was left stays where it was moved to")
    func movedBeforeLeaving() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        let two = try #require(
            pane.panel.displayedIndex(ofID: fixture.path("tree").appending("two.txt"))
        )
        pane.panel.moveCursor(to: two)
        pane.selectTab(at: 1)
        pane.selectTab(at: 0)

        try await settleUntil { markedNames(in: pane) == ["one.txt", "nested.txt"] }
        #expect(pane.panel.currentEntry?.name == "two.txt")
    }

    /// The same drop met without a restore: opening a slow folder and leaving before it has listed.
    @Test("a folder opened just before the tab was left lists when it is shown again")
    func openedThenLeft() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let shown = PersistedTab(
            path: fixture.path("tree"),
            sort: .default,
            columns: nil,
            viewMode: .tree
        )
        let other = PersistedTab(path: fixture.path("other"), sort: .default, columns: nil)
        let pane = fixture.launch([shown, other])
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].hasLoaded }
        // The listing lands on this actor, which is not given up before the tab is left.
        pane.toggleTreeExpansion(for: fixture.path("tree").appending("sub"))
        pane.selectTab(at: 1)
        try await settleUntil { pane.tabs[1].hasLoaded }
        pane.selectTab(at: 0)

        try await settleUntil { rowNames(in: pane).contains("nested.txt") }
        #expect(pane.panel.currentEntry?.name == "sub")
    }

    @Test("an open folder deleted meanwhile closes, and what waited inside it is given up")
    func openFolderGone() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        pane.selectTab(at: 1)
        fixture.remove("tree/sub")
        pane.selectTab(at: 0)

        try await settleUntil { pane.panel.tree?.expanded.isEmpty == true }
        try await settleUntil { !pane.tabs[0].hasPendingRestore }
        #expect(markedNames(in: pane) == ["one.txt"])
    }

    @Test("a navigation that fails leaves the tree to finish its restore")
    func failedNavigation() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        pane.navigate(to: fixture.path("missing"), unasked: true)

        try await settleUntil { pane.panel.currentEntry?.name == "nested.txt" }
        #expect(pane.panel.path == fixture.path("tree"))
        #expect(markedNames(in: pane) == ["one.txt", "nested.txt"])
    }

    @Test("a walk back that finds its folder gone leaves the tree to finish its restore")
    func walkToAGoneFolder() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        var trail = NavigationHistory(initialPath: fixture.path("missing"))
        trail.visit(fixture.path("tree"))
        pane.tabs[0].history = trail
        pane.goBack(nil)

        try await settleUntil { pane.panel.currentEntry?.name == "nested.txt" }
        #expect(!pane.tabs[0].history.canGoBack)
        #expect(markedNames(in: pane) == ["one.txt", "nested.txt"])
    }

    /// The server's password is not on file, so the walk is refused before anything is contacted.
    @Test("a walk back to a server it cannot sign in to leaves the tree to finish its restore")
    func refusedWalk() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        let server = SFTPLocation(host: "interrupted-restore.invalid", username: "a")
        let endpoint = ServerEndpoint.sftp(location: server, authentication: .password)
        let backend = try #require(endpoint.backendID)
        var trail = NavigationHistory(initialPath: VFSPath(backend: backend, path: "/"))
        trail.visit(fixture.path("tree"))
        pane.tabs[0].history = trail
        pane.tabs[0].trailEndpoints = [backend: endpoint]
        pane.goBack(nil)
        try #require(pane.panel.path == fixture.path("tree") && pane.tabs[0].history.walk == nil)

        try await settleUntil { pane.panel.currentEntry?.name == "nested.txt" }
        #expect(markedNames(in: pane) == ["one.txt", "nested.txt"])
    }

    @Test("a tree turned into a list halfway has nothing left to wait for")
    func turnedIntoAList() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        pane.toggleViewMode(.tree)
        pane.selectTab(at: 1)
        pane.selectTab(at: 0)

        #expect(!pane.tabs[0].hasPendingRestore)
        #expect(try fixture.quit(pane).first?.markedPaths == ["one.txt"])
    }

    // MARK: - Arriving under an open rename

    /// `pane` in a window of its own, for a name field that is really edited. It has to leave the window
    /// before its folder is deleted (`RetainedWindows`).
    private func window(for pane: PanelViewController) -> NSWindow {
        let window = QuietWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        RetainedWindows.all.append(window)
        window.contentViewController = pane
        return window
    }

    /// F2 on `name` in the folder `tree`, and the editor it opens.
    private func openRename(of name: String, in pane: PanelViewController) throws -> NSTextView {
        pane.focusTable()
        let index = try #require(pane.panel.displayedIndex(ofID: pane.panel.path.appending(name)))
        pane.surface.placeCursor(onRow: pane.parentRowCount + index)
        pane.beginRename()
        return try #require(pane.view.window?.firstResponder as? NSTextView)
    }

    /// `sub`'s rows arriving now, as its listing lands.
    private func listSub(in pane: PanelViewController, duringRestore: Bool = false) async -> TreeChildLoadOutcome {
        let sub = pane.panel.path.appending("sub")
        return await pane.performTreeChildLoad(
            pane.treeChildLoadPlan(for: sub, duringRestore: duringRestore)
        )
    }

    /// Rows drawn under an open name field take the field away, so the ones that arrive meanwhile wait
    /// for the rename to end. Until 2026-12-22 they were thrown away and the folder stayed open and empty.
    @Test("a folder that lists while a name is being typed shows its rows once that is over", arguments: [
        "typed", nil
    ])
    func listedUnderARename(typed: String?) async throws {
        let fixture = try Fixture(folders: ["tree"])
        defer { fixture.remove() }
        let pane = fixture.launch([
            PersistedTab(path: fixture.path("tree"), sort: .default, columns: nil, viewMode: .tree)
        ])
        let window = window(for: pane)
        defer { window.contentViewController = nil }
        try await settleUntil { pane.tabs[0].hasLoaded }
        pane.panel.expand(fixture.path("tree").appending("sub"))
        let editor = try openRename(of: "one.txt", in: pane)
        if let typed { editor.insertText(typed, replacementRange: editor.selectedRange()) }

        #expect(await listSub(in: pane) == .held)
        #expect(window.firstResponder === editor)
        #expect(editor.string == "\(typed ?? "one").txt")
        #expect(!rowNames(in: pane).contains("nested.txt"))

        pane.focusTable()
        try await settleUntil {
            rowNames(in: pane).contains("nested.txt")
                && pane.panel.currentEntry?.name == "\(typed ?? "one").txt"
        }
    }

    @Test("a restore waits for a rename too, and leaves the cursor on the row that was renamed")
    func restoreUnderARename() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        let window = window(for: pane)
        defer { window.contentViewController = nil }
        _ = try openRename(of: "two.txt", in: pane)
        #expect(await listSub(in: pane, duringRestore: true) == .held)
        #expect(try fixture.quit(pane).first?.markedPaths == ["one.txt", "sub/nested.txt"])

        pane.focusTable()
        try await settleUntil { markedNames(in: pane) == ["one.txt", "nested.txt"] }
        #expect(pane.panel.currentEntry?.name == "two.txt")
        #expect(!pane.tabs[0].hasPendingRestore)
    }

    @Test("rows held by a rename do not reach the tab shown next, and come back with their own")
    func tabChangedUnderARename() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        let window = window(for: pane)
        defer { window.contentViewController = nil }
        _ = try openRename(of: "two.txt", in: pane)
        #expect(await listSub(in: pane, duringRestore: true) == .held)

        // The edit ends inside the tab change, as the table takes the other tab's rows.
        pane.selectTab(at: 1)
        #expect(pane.renamingEntryID == nil)
        try await settleUntil { pane.tabs[1].hasLoaded }
        #expect(
            pane.panel.displayedEntries.map(\.name) == ["sub", "one.txt", "three.txt", "two.txt"]
        )

        pane.selectTab(at: 0)
        try await settleUntil { markedNames(in: pane) == ["one.txt", "nested.txt"] }
        #expect(pane.panel.currentEntry?.name == "two.txt")
    }
}
