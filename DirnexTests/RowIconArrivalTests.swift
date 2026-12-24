import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The loop behind Oleg's blinking icons (2026-11-17): an arrival made every pane ask again for all
/// its rows, so a row whose image the cache had let go of got its placeholder back and another load,
/// whose arrival asked again. `NSCache` lets go under memory pressure, which a test cannot raise, so
/// these make the loader forget the keys themselves (`RowIconLoader.forget`), in a real pane in a
/// window, drawing real folders' icons.
///
/// Serialized because the loader is one for the app and its test hooks are too; the fixture's folders
/// have names of their own, so a pane in another suite drawing at the same time counts for nothing here.
@MainActor
@Suite("Row icon arrivals", .serialized)
struct RowIconArrivalTests {
    @Test("an arrival puts each image in its row, one load per row")
    func arrivalFillsRows() async throws {
        let fixture = try IconFixture()
        defer { fixture.remove() }
        let loads = LoadCounter(under: fixture.directory)
        defer { loads.stop() }

        try await fixture.drawRows()
        try await settleUntil(within: rowIconBudget) { fixture.allLoaded }
        #expect(loads.counts.count == IconFixture.names.count)
        #expect(loads.counts.values.allSatisfy { $0 == 1 })
    }

    @Test("a cache that let a drawn icon go neither blanks its row nor loads it again")
    func forgottenIconStaysDrawn() async throws {
        let fixture = try IconFixture()
        defer { fixture.remove() }
        let loads = LoadCounter(under: fixture.directory)
        defer { loads.stop() }
        try await fixture.drawRows()
        try await settleUntil(within: rowIconBudget) { fixture.allLoaded }
        let drawn = fixture.images
        let before = loads.counts
        try #require(before.count == IconFixture.names.count)

        RowIconLoader.shared.forget(loads.keys)
        // Another image arriving, as any load anywhere in the app does: nothing here may ask.
        NotificationCenter.default.post(name: RowIconLoader.didLoadNotification, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.images == drawn)
        #expect(loads.counts == before)

        // And a re-ask, as coming to the front makes (`FileIconProvider.forgetTypeIcons`): the rows
        // still draw their images, so the loader answers with those whatever the cache let go of.
        NotificationCenter.default.post(name: FileIconProvider.typeIconsDidChange, object: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(fixture.images == drawn)
        #expect(loads.counts == before)
    }

    /// The loader keeps 256 requests waiting and drops the oldest, so a row asked for before a long
    /// scroll's worth of others never loads unless it asks again. An arrival is what makes it ask.
    @Test("a row whose request a full queue dropped is asked for again when another image arrives")
    func droppedRequestIsAskedAgain() async throws {
        let fixture = try IconFixture()
        defer { fixture.remove() }
        let loads = LoadCounter(under: fixture.directory)
        defer { loads.stop() }
        RowIconLoader.shared.holdsLoads = true
        defer { RowIconLoader.shared.holdsLoads = false }

        try await fixture.drawRows()
        #expect(loads.counts.isEmpty)
        // Newer requests than the rows' own, enough to push those off the end of the queue.
        let elsewhere = "/RowIconArrivalTests-gone-\(UUID().uuidString)"
        for index in 0..<300 {
            _ = RowIconLoader.shared.image(for: RowIconLoader.Key(
                path: "\(elsewhere)/\(index)",
                modified: Date(timeIntervalSince1970: 0),
                size: 0,
                kind: .item,
                pointSize: 16,
                scale: 2,
                appearance: NSAppearance.Name.aqua.rawValue
            ))
        }
        RowIconLoader.shared.holdsLoads = false
        try await settleUntil(within: rowIconBudget) { fixture.allLoaded }
        #expect(loads.counts.count == IconFixture.names.count)
    }

    @Test("an icon the cache lets go of as soon as it is stored stops loading once it is drawn")
    func iconTheCacheKeepsDroppingStopsLoading() async throws {
        let fixture = try IconFixture()
        defer { fixture.remove() }
        let loads = LoadCounter(under: fixture.directory)
        defer { loads.stop() }
        // The worst a cache under pressure can do: nothing it is given survives to be asked for.
        RowIconLoader.shared.didStore = { key, _ in
            if key.path.hasPrefix(fixture.directory) { RowIconLoader.shared.forget([key]) }
        }
        defer { RowIconLoader.shared.didStore = nil }

        try await fixture.drawRows()
        try await settleUntil(within: rowIconBudget) { fixture.allLoaded }
        let settled = loads.counts
        try await Task.sleep(for: .milliseconds(500))
        #expect(fixture.allLoaded)
        #expect(settled.count == IconFixture.names.count)
        #expect(loads.counts == settled, "loads went on: \(settled) then \(loads.counts)")
    }
}

/// How long each wait for a load, a listing or a draw may take. 60 s rather than the house 30: in a
/// full run on 2026-11-24 the first test here passed in 52 s and 63 s across three waits, and one had
/// run out at 30 s before (PLAN.md ▸ macOS 27.2). A wait for something returns as soon as it is true,
/// so this costs a green run nothing; the fixed holds after a forget are claims and stay as they are.
private let rowIconBudget = Duration.seconds(60)

/// Three real folders in a folder of their own, and a pane drawing them.
@MainActor
private struct IconFixture {
    static let names = ["one", "two", "three"]
    let directory: String
    private let source: WindowedPane

    init() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("RowIconArrivalTests-\(UUID().uuidString)", isDirectory: true)
        for name in Self.names {
            try FileManager.default.createDirectory(
                at: url.appendingPathComponent(name),
                withIntermediateDirectories: true
            )
        }
        directory = url.path
        let here = VFSPath.local(directory)
        let entries = Self.names.map { Handoff.local("\(url.path)/\($0)", kind: .directory) }
        source = windowedPane(at: here, backend: Handoff.StubBackend(listings: [here: entries]))

        // A badge scan or a preference test can reload the whole table after its icons arrive.
        // Keep the pane's normal icon observers so the loader still has to reach the visible cells.
        for name in [
            CloudSyncStatusProvider.didChangeNotification, FinderTagProvider.didChangeNotification,
            AppPreferences.paletteDidChange, AppPreferences.rowDensityDidChange,
            FileColorRuleStore.didChangeNotification
        ] {
            NotificationCenter.default.removeObserver(source.pane, name: name, object: nil)
        }
    }

    func remove() {
        source.window.contentViewController = nil
        try? FileManager.default.removeItem(atPath: directory)
    }

    /// Let the table make its own visible cells. A cell requested with `makeIfNecessary` can
    /// differ from the cell AppKit later draws for that row.
    func drawRows() async throws {
        try await settleUntil(within: rowIconBudget) { source.pane.tabs[0].hasLoaded }
        try await settleUntil(within: rowIconBudget) {
            source.window.layoutIfNeeded()
            source.window.displayIfNeeded()
            return images.allSatisfy { $0 != nil }
        }
        let table = source.pane.tableView
        try #require(
            table.rows(in: table.visibleRect).length == source.pane.parentRowCount + Self.names.count
        )
    }

    /// Each folder's row draws a loaded image, not the folder placeholder it starts with.
    var allLoaded: Bool {
        images.allSatisfy { $0 != nil && $0 != ObjectIdentifier(FileIconProvider.parentIcon) }
    }

    /// What each folder's row draws now, by identity.
    var images: [ObjectIdentifier?] {
        let pane = source.pane
        return (0..<Self.names.count).map { offset in
            nameCell(pane.parentRowCount + offset, in: pane)?.imageView?.image
                .map(ObjectIdentifier.init)
        }
    }

    private func nameCell(_ row: Int, in pane: PanelViewController) -> FileCellView? {
        let column = pane.tableView.column(
            withIdentifier: NSUserInterfaceItemIdentifier(PanelViewController.Column.name.rawValue)
        )
        return pane.tableView.view(atColumn: column, row: row, makeIfNecessary: false) as? FileCellView
    }
}

/// How many loads have started for each path under one folder, and the keys they started for.
@MainActor
private final class LoadCounter {
    private(set) var counts: [String: Int] = [:]
    private(set) var keys: [RowIconLoader.Key] = []

    init(under directory: String) {
        RowIconLoader.shared.didStartLoad = { [weak self] key in
            guard let self, key.path.hasPrefix(directory) else { return }
            counts[key.path, default: 0] += 1
            keys.append(key)
        }
    }

    func stop() {
        RowIconLoader.shared.didStartLoad = nil
    }
}
