import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// A restored tab that has not shown what it was restored with is written back down **as it was
/// restored**, not as the empty pane it still is.
///
/// A tab's cursor, marks and open tree folders wait on the tab until its folder lists, and its own
/// `Panel` is empty until then. `persistState` read only the `Panel`, so a tab nobody opened in a
/// session lost all three on quit, and the next launch opened it at the top with nothing marked (seen
/// 2026-12-22). The same went for a tab whose folder would not list, or had not yet.
///
/// The other half is that a tab somebody *has* used is written as it stands on screen, so nothing left
/// over from the restore may speak for it.
@Suite("Unopened tab persistence")
@MainActor
struct UnopenedTabPersistenceTests {
    // MARK: - Fixtures

    private typealias Fixture = RestoredTabFixture

    /// Every field a tab is written with, as the bytes on disk.
    private static func written(_ tab: PersistedTab) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try #require(String(bytes: encoder.encode(tab), encoding: .utf8))
    }

    // MARK: - A tab nobody opened

    @Test("tabs nobody opens are written back exactly as they were restored, launch after launch")
    func unopenedTabsSurviveEveryLaunch() async throws {
        let fixture = try Fixture(folders: ["shown", "flat", "tree", "parent"])
        defer { fixture.remove() }
        let unopened = [
            fixture.flatTab("flat"),
            fixture.treeTab("tree"),
            fixture.parentRowTab("parent")
        ]
        var saved = [PersistedTab(path: fixture.path("shown"), sort: .default, columns: nil)] + unopened

        for launch in 1...3 {
            let pane = fixture.launch(saved)
            pane.loadViewIfNeeded()
            try await settleUntil { pane.tabs[0].hasLoaded }
            saved = try fixture.quit(pane)
            #expect(
                try saved.dropFirst().map(Self.written) == unopened.map(Self.written),
                "launch \(launch)"
            )
        }

        // …and one of them opened at last is where it was left, two quits ago.
        let pane = fixture.launch(saved)
        pane.loadViewIfNeeded()
        pane.selectTab(at: 2)
        try await settleUntil { pane.panel.currentEntry?.name == "nested.txt" }
        #expect(Set(pane.panel.selectedEntries.map(\.name)) == ["one.txt", "nested.txt"])
    }

    // MARK: - A tab whose folder has not listed

    @Test("a quit before the folder has listed keeps what the tab was restored with")
    func stillLoadingAtQuit() throws {
        let fixture = try Fixture(folders: ["tree"])
        defer { fixture.remove() }
        let tab = fixture.treeTab("tree")
        let pane = fixture.launch([tab])
        pane.loadViewIfNeeded()
        // The listing lands on this actor, which has not been given up since it was asked for.
        try #require(!pane.tabs[0].hasLoaded)

        #expect(try fixture.quit(pane).map(Self.written) == [Self.written(tab)])
    }

    @Test("a folder that would not list keeps what the tab was restored with")
    func failedListing() async throws {
        let fixture = try Fixture(folders: ["flat"])
        defer { fixture.remove() }
        let tab = fixture.flatTab("flat")
        let pane = fixture.launch([tab])
        fixture.remove("flat")
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].offlineReason != nil }

        #expect(try fixture.quit(pane).map(Self.written) == [Self.written(tab)])
    }

    /// The pane draws a stood-down tab with no rows, which parks its cursor on `..`: that is where an
    /// empty pane's cursor goes, not where anybody left it.
    @Test("a server tab left disconnected keeps what it was restored with, `..` or not", arguments: [
        "two.txt", nil
    ])
    func stoodDown(cursor: String?) throws {
        let fixture = try Fixture(folders: ["flat"])
        defer { fixture.remove() }
        var tab = fixture.flatTab("flat")
        tab.cursorPath = cursor
        let pane = fixture.launch([tab])
        pane.loadViewIfNeeded()
        pane.standDown(pane.tabs[0], reason: .serversNotContactedUnasked)
        #expect(pane.cursorOnParentRow)

        #expect(try fixture.quit(pane).map(Self.written) == [Self.written(tab)])
    }

    /// A pane whose first listing failed is re-listed by the poll, which puts no cursor or mark back.
    @Test("rows a refresh brought in speak for the tab once somebody has used them")
    func listedByARefresh() async throws {
        let fixture = try Fixture(folders: ["flat"])
        defer { fixture.remove() }
        let tab = fixture.flatTab("flat")
        let pane = fixture.launch([tab])
        fixture.remove("flat")
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].offlineReason != nil }
        try fixture.fill("flat")
        let plan = try #require(pane.listRefreshPlan(for: fixture.path("flat")))
        await pane.performListRefresh(plan, wake: .poll)
        try #require(pane.panel.count == 4)

        #expect(try fixture.quit(pane).map(Self.written) == [Self.written(tab)])

        let three = try #require(
            pane.panel.displayedIndex(ofID: fixture.path("flat").appending("three.txt"))
        )
        pane.panel.moveCursor(to: three)
        pane.cursorOnParentRow = false
        let used = try #require(try fixture.quit(pane).first)
        #expect(used.cursorPath == "three.txt")
        #expect(used.markedPaths == nil)
    }

    // MARK: - A tree whose open folders are still listing

    @Test("a cursor and a mark waiting for an open folder are written with the marks already back")
    func openFolderStillListing() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()

        let saved = try #require(try fixture.quit(pane).first)
        #expect(saved.cursorPath == "sub/nested.txt")
        #expect(saved.markedPaths == ["one.txt", "sub/nested.txt"])
        #expect(saved.expandedPaths == ["sub"])
    }

    @Test("a cursor moved while an open folder is still listing is written where it was moved to")
    func movedWhileListing() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        let two = try #require(
            pane.panel.displayedIndex(ofID: fixture.path("tree").appending("two.txt"))
        )
        pane.panel.moveCursor(to: two)

        #expect(try fixture.quit(pane).first?.cursorPath == "two.txt")
    }

    @Test("a tab left halfway keeps what was waiting, and so does one just shown again")
    func leftHalfwayThenShownAgain() async throws {
        let fixture = try Fixture(folders: ["tree", "other"])
        defer { fixture.remove() }
        let pane = try await fixture.halfRestoredTree()
        for index in [1, 0] {
            pane.selectTab(at: index)
            let saved = try #require(try fixture.quit(pane).first)
            #expect(saved.cursorPath == "sub/nested.txt")
            #expect(saved.markedPaths == ["one.txt", "sub/nested.txt"])
        }
    }

    @Test("a folder waiting for its share to mount is still written as open")
    func folderInsideAnUnmountedShare() throws {
        let fixture = try Fixture(folders: ["tree"])
        defer { fixture.remove() }
        let pane = fixture.launch([fixture.treeTab("tree")])
        let tab = pane.tabs[0]
        tab.pendingExpandedPaths = nil
        tab.pendingShareExpansions = ["media": ["media/Films", "media/Music"]]
        pane.panel.enterTreeMode()
        pane.panel.expand(fixture.path("tree").appending("media"))

        #expect(pane.persistedExpandedPaths(for: tab) == ["media", "media/Films", "media/Music"])
    }

    // MARK: - A tab whose volume has gone

    @Test("a tab sent Home because its volume went takes nothing from the folder it was in")
    func volumeGone() throws {
        let fixture = try Fixture(folders: ["shown", "volume/tree"])
        defer { fixture.remove() }
        let shown = PersistedTab(path: fixture.path("shown"), sort: .default, columns: nil)
        let pane = fixture.launch([shown, fixture.treeTab("volume/tree")])

        #expect(pane.recoverIfBrowsing(unmountedVolumeAt: fixture.path("volume")))

        let saved = try #require(try fixture.quit(pane).last)
        #expect(saved.vfsPath == .local(NSHomeDirectory()))
        #expect(saved.cursorPath == nil)
        #expect(saved.markedPaths == nil)
        #expect(saved.expandedPaths == nil)
        #expect(!pane.tabs[1].hasPendingRestore)
    }
}
