import AppKit
import DirnexCore
import Foundation
import os
import Testing

@testable import Dirnex

/// Two folders whose rows a test can change between two listings.
private final class ChangingBackend: VFSBackend, @unchecked Sendable {
    private let listings: OSAllocatedUnfairLock<[VFSPath: [FileEntry]]>

    init(_ listings: [VFSPath: [FileEntry]]) {
        self.listings = OSAllocatedUnfairLock(initialState: listings)
    }

    var id: VFSBackendID { .local }
    var capabilities: VFSCapabilities { .read }

    func listDirectory(at path: VFSPath) throws -> [FileEntry] {
        listings.withLock { $0[path] ?? [] }
    }

    func stat(at path: VFSPath) throws -> FileEntry { throw VFSError.notFound(path) }

    func add(_ entry: FileEntry, to path: VFSPath) {
        listings.withLock { $0[path, default: []].append(entry) }
    }
}

/// A sort runs off the main thread, so something else can happen before its rows land
/// (`PanelViewController+Sort`). Whatever it is, the pane ends in the order picked last, over the
/// newest rows.
@MainActor
@Suite("A sort that something else happens during", .serialized)
struct SortLandingTests {
    private static let folder = VFSPath.local("/tmp/dirnex-landing")
    private static let other = VFSPath.local("/tmp/dirnex-landing-other")

    private static func file(_ name: String, _ size: Int64, in folder: VFSPath = folder) -> FileEntry {
        Handoff.entry(folder.appending(name), size: size)
    }

    /// By name a b c, and by size b c a.
    private static let files = [file("a.txt", 30), file("b.txt", 10), file("c.txt", 20)]
    /// Between `c.txt` and `a.txt` by size, and last by name.
    private static let late = file("d.txt", 25)

    private struct Fixture {
        let pane: PanelViewController
        let backend: ChangingBackend

        @MainActor var names: [String] { pane.panel.displayedEntries.map(\.name) }
        @MainActor var tab: PanelTab { pane.tabs[pane.activeTabIndex] }

        @MainActor
        func settle() async throws {
            try await settleUntil { tab.requestedSort == nil }
        }
    }

    private func makeFixture(restorationKey: String? = nil) async throws -> Fixture {
        let backend = ChangingBackend([
            Self.folder: Self.files,
            Self.other: [
                Self.file("big.txt", 9, in: Self.other),
                Self.file("small.txt", 1, in: Self.other)
            ]
        ])
        let pane = PanelViewController(
            backend: backend,
            restoration: nil,
            defaultPath: Self.folder,
            restorationKey: restorationKey
        )
        pane.tabStateDefaults = TabStateScratch.defaults
        pane.loadViewIfNeeded()
        try await settleUntil { pane.tabs[0].hasLoaded }
        return Fixture(pane: pane, backend: backend)
    }

    /// The pane showing `files` as a search's hits, which nothing re-lists.
    private func showResults(in pane: PanelViewController) {
        pane.landResults(
            Self.files,
            as: .init(
                pathSummary: "txt", sort: FileSort(key: .name), query: nil, scope: nil, title: "txt"
            ),
            over: pane.resultsTarget(inNewTab: false)
        )
    }

    @Test("a second pick starts from the first, not from the order still on screen")
    func twoPicksInARow() async throws {
        let fixture = try await makeFixture()
        fixture.pane.sortBySize(nil)
        fixture.pane.sortDescending(nil)
        #expect(fixture.pane.currentSort == FileSort(key: .size, ascending: false))
        try await fixture.settle()
        #expect(fixture.names == ["a.txt", "c.txt", "b.txt"])
        #expect(fixture.pane.panel.model.sort == FileSort(key: .size, ascending: false))
    }

    @Test("picking the order the pane is leaving keeps it")
    func pickingBack() async throws {
        let fixture = try await makeFixture()
        fixture.pane.sortBySize(nil)
        fixture.pane.sortByName(nil)
        try await fixture.settle()
        #expect(fixture.names == ["a.txt", "b.txt", "c.txt"])
        #expect(fixture.pane.panel.model.sort == FileSort(key: .name))
    }

    @Test("a re-list planned before the pick lands in the new order")
    func relistFromBefore() async throws {
        let fixture = try await makeFixture()
        let plan = try #require(fixture.pane.listRefreshPlan(for: Self.folder))
        fixture.pane.sortBySize(nil)
        try await fixture.settle()

        fixture.backend.add(Self.late, to: Self.folder)
        await fixture.pane.performListRefresh(plan, wake: .poll)
        #expect(fixture.names == ["b.txt", "c.txt", "d.txt", "a.txt"])
        #expect(fixture.pane.panel.model.sort == FileSort(key: .size))
    }

    @Test("a re-list begun after the pick neither drops it nor loses the new row")
    func relistFromAfter() async throws {
        let fixture = try await makeFixture()
        fixture.pane.sortBySize(nil)
        fixture.backend.add(Self.late, to: Self.folder)
        fixture.pane.refreshCurrentDirectory()
        try await settleUntil { fixture.names.contains("d.txt") && fixture.tab.requestedSort == nil }
        #expect(fixture.names == ["b.txt", "c.txt", "d.txt", "a.txt"])
    }

    @Test("rows changed in place while it ran are the ones sorted")
    func rowsChangedInPlace() async throws {
        let fixture = try await makeFixture()
        showResults(in: fixture.pane)
        fixture.pane.sortBySize(nil)
        // What a rename in a search listing does: the same rows, one under a new name.
        let listing = fixture.pane.panel.model.listing
        fixture.pane.panel.setModel(DirectoryModel(
            listing: DirectoryListing(
                path: listing.path,
                entries: [Self.file("renamed.txt", 30)] + listing.entries.dropFirst()
            ),
            sort: fixture.pane.panel.model.sort
        ))
        try await fixture.settle()
        #expect(fixture.names == ["b.txt", "c.txt", "renamed.txt"])
    }

    @Test("an open rename is waited for, in a listing nothing re-lists too")
    func anOpenRename() async throws {
        let fixture = try await makeFixture()
        let pane = fixture.pane
        showResults(in: pane)
        pane.renamingEntryID = Self.files[0].path
        pane.sortBySize(nil)
        try await settleUntil { pane.renamePendingRefresh }
        #expect(fixture.names == ["a.txt", "b.txt", "c.txt"])

        pane.renameWasCancelled = true
        pane.controlTextDidEndEditing(Notification(
            name: NSControl.textDidEndEditingNotification, object: NSTextField()
        ))
        try await fixture.settle()
        #expect(fixture.names == ["b.txt", "c.txt", "a.txt"])
    }

    @Test("a folder opened at once is listed in the order picked")
    func navigatingAtOnce() async throws {
        let fixture = try await makeFixture()
        fixture.pane.sortBySize(nil)
        fixture.pane.navigate(to: Self.other)
        try await settleUntil { fixture.pane.panel.path == Self.other && fixture.tab.requestedSort == nil }
        #expect(fixture.names == ["small.txt", "big.txt"])
    }

    @Test("a tab opened at once has it too, and the tab left behind is not waited for")
    func newTabAtOnce() async throws {
        let fixture = try await makeFixture()
        let first = fixture.tab
        fixture.pane.sortBySize(nil)
        fixture.pane.newTab(nil)
        #expect(fixture.tab !== first)
        #expect(fixture.pane.currentSort == FileSort(key: .size))
        try await settleUntil { first.requestedSort == nil && fixture.tab.hasLoaded }
        #expect(fixture.names == ["b.txt", "c.txt", "a.txt"])
    }

    @Test("the tab is saved in the order, and comes back in it")
    func savedAndRestored() async throws {
        let key = "sort-test-\(UUID().uuidString)"
        let fixture = try await makeFixture(restorationKey: key)
        fixture.pane.sortByExtension(nil)
        fixture.pane.sortDescending(nil)
        try await fixture.settle()

        let saved = try #require(TabPersistence.load(paneKey: key, from: TabStateScratch.defaults))
        let picked = FileSort(key: .fileExtension, ascending: false)
        #expect(saved.tabs.map(\.fileSort) == [picked])
        let layout = PanelViewController.restoredLayout(
            from: saved, defaultPath: Self.folder, showHidden: false
        )
        #expect(layout.tabs.first?.panel.model.sort == picked)
    }
}
