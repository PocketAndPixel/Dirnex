import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// A disk whose slow folders list only once they are released, and whose every folder holds one file.
/// The listing blocks a `BlockingWork` thread, as a real slow one does, so the main actor stays free.
private final class SlowBackend: VFSBackend, @unchecked Sendable {
    let slow: Set<VFSPath>
    let failing: Set<VFSPath>
    private let release = DispatchSemaphore(value: 0)

    init(slow: Set<VFSPath>, failing: Set<VFSPath> = []) {
        self.slow = slow
        self.failing = failing
    }

    /// Let one waiting listing answer.
    func answer() { release.signal() }

    var id: VFSBackendID { .local }
    var capabilities: VFSCapabilities { .read }

    func listDirectory(at path: VFSPath) throws -> [FileEntry] {
        if slow.contains(path) { release.wait() }
        if failing.contains(path) { throw VFSError.permissionDenied(path) }
        return [try stat(at: path.appending("in-\(path.lastComponent)"))]
    }

    func stat(at path: VFSPath) throws -> FileEntry {
        FileEntry(
            path: path,
            name: path.lastComponent,
            kind: .file,
            byteSize: 1,
            modificationDate: FileEntry.unknownDate,
            creationDate: FileEntry.unknownDate,
            isHidden: false,
            permissions: 0o644,
            inode: 0
        )
    }
}

/// The status line says what is being opened once that has taken a moment, and stops as soon as the
/// pane is no longer waiting for it (`PanelViewController+Opening`).
///
/// The delay itself is a timer, so a test that needs the notice up calls `showOpening` as the timer
/// does, and only the first test waits for the timer.
@Suite("A pane says what it is opening")
@MainActor
struct PaneOpeningNoticeTests {
    private static let home = VFSPath.local("/fixture/home")
    private static let archive = VFSPath(
        backend: .archive(forArchiveAt: "/fixture/home/Photos.zip"),
        path: "/"
    )

    /// A pane listing `home`, whose view is never loaded: every assertion reads the label, the
    /// spinner and the model.
    private static func pane(_ backend: SlowBackend) throws -> PanelViewController {
        let pane = PanelViewController(
            backend: backend,
            restoration: nil,
            defaultPath: home,
            restorationKey: nil
        )
        try pane.panel.setModel(listing(home, from: backend))
        pane.tabs[0].hasLoaded = true
        pane.updateChrome()
        return pane
    }

    private static func listing(_ path: VFSPath, from backend: SlowBackend) throws -> DirectoryModel {
        try DirectoryModel(
            listing: DirectoryListing(path: path, entries: [backend.stat(at: path.appending("a"))])
        )
    }

    private static func isShown(_ pane: PanelViewController) -> Bool {
        pane.pendingOpening?.isShown == true && !pane.openingSpinner.isHidden
    }

    /// Put the notice up now, as its timer would.
    private static func show(_ pane: PanelViewController) throws {
        try pane.showOpening(#require(pane.pendingOpening))
    }

    @Test("a slow archive is named beside a spinner until it lists")
    func slowArchive() async throws {
        let backend = SlowBackend(slow: [Self.archive])
        let pane = try Self.pane(backend)
        let counted = pane.statusLabel.stringValue

        pane.navigate(to: Self.archive)
        #expect(pane.statusLabel.stringValue == counted)
        #expect(pane.openingSpinner.isHidden)

        try await settleUntil { Self.isShown(pane) }
        #expect(pane.statusLabel.stringValue.contains("Photos.zip"))
        // The folder being left stays on screen, and moving about in it leaves the notice up.
        #expect(pane.panel.path == Self.home)
        pane.updateChrome()
        #expect(pane.statusLabel.stringValue.contains("Photos.zip"))

        backend.answer()
        try await settleUntil { pane.panel.path == Self.archive }
        #expect(pane.pendingOpening == nil)
        #expect(pane.openingSpinner.isHidden)
        #expect(pane.statusLabel.stringValue == counted)
    }

    @Test("a load that is over before the delay never shows")
    func quickLoad() throws {
        let pane = try Self.pane(SlowBackend(slow: []))
        let counted = pane.statusLabel.stringValue

        let opening = pane.beginOpening("nas")
        pane.endOpening(opening)
        pane.showOpening(opening)

        #expect(pane.openingSpinner.isHidden)
        #expect(pane.statusLabel.stringValue == counted)
    }

    @Test("a load that fails takes its notice down")
    func failedLoad() async throws {
        let backend = SlowBackend(slow: [Self.archive], failing: [Self.archive])
        let pane = try Self.pane(backend)

        // Unasked, so the failure is written on the pane rather than raised as an alert.
        pane.navigate(to: Self.archive, unasked: true)
        try Self.show(pane)
        #expect(Self.isShown(pane))

        backend.answer()
        try await settleUntil { pane.tabs[0].offlineReason != nil }
        #expect(pane.pendingOpening == nil)
        #expect(pane.openingSpinner.isHidden)
        #expect(!pane.statusLabel.stringValue.contains("Photos.zip"))
    }

    @Test("whoever was replaced cannot take down the notice that replaced it")
    func replaced() throws {
        let pane = try Self.pane(SlowBackend(slow: []))
        let first = pane.beginOpening("first")
        pane.showOpening(first)
        let second = pane.beginOpening("second")

        pane.endOpening(first)

        #expect(Self.isShown(pane))
        #expect(pane.statusLabel.stringValue.contains("second"))
        pane.endOpening(second)
        #expect(pane.openingSpinner.isHidden)
    }

    /// `..` out of a share connects to its server and then lists it, two waits the user sees as one.
    @Test("a connect hands its notice to the listing that follows, without a gap")
    func connectThenList() async throws {
        let list = VFSPath(backend: .smbServer(SMBLocation(host: "nas")), path: "/")
        let backend = SlowBackend(slow: [list])
        let pane = try Self.pane(backend)
        let (connected, connect) = AsyncStream<Void>.makeStream()

        pane.runConnect(host: "nas", focusing: false) {
            for await _ in connected { break }
            pane.navigate(to: list)
            // In the turn the connect landed, before any delay could have run again.
            #expect(Self.isShown(pane))
            return .succeeded
        }
        try Self.show(pane)
        #expect(pane.statusLabel.stringValue.contains("nas"))

        connect.yield()
        try await settleUntil { pane.pendingOpening?.name == PanelTab.placeName(for: list) }
        #expect(Self.isShown(pane))

        backend.answer()
        try await settleUntil { pane.panel.path == list }
        #expect(pane.pendingOpening == nil)
        #expect(pane.openingSpinner.isHidden)
    }

    /// A tab whose listing stands on its own — an archive, a server, search results — re-lists
    /// nothing when it is shown, so nothing else would drop the load the other tab was waiting for.
    @Test("switching to another tab drops the load, its notice and its rows")
    func tabSwitch() async throws {
        let backend = SlowBackend(slow: [Self.archive])
        let pane = try Self.pane(backend)
        let other = VFSPath(backend: .archive(forArchiveAt: "/fixture/home/Other.zip"), path: "/")
        let tab = PanelTab(path: other)
        try tab.panel.setModel(Self.listing(other, from: backend))
        tab.hasLoaded = true
        pane.tabs.append(tab)

        pane.navigate(to: Self.archive)
        try Self.show(pane)
        pane.selectTab(at: 1)

        #expect(pane.pendingOpening == nil)
        #expect(pane.openingSpinner.isHidden)
        backend.answer()
        // The late listing has nothing to wait on when it is dropped. A listing here lands in
        // milliseconds, which is what this is sized against.
        try await Task.sleep(for: .milliseconds(500))
        #expect(pane.panel.path == other)
        #expect(pane.tabs[0].panel.path == Self.home)
    }

    @Test("the spinner neither moves the file list nor lets a long name widen the pane")
    func layout() throws {
        let pane = try Self.pane(SlowBackend(slow: []))
        // Held at a width the way the split view holds it: firmly, but not so firmly that a pane
        // insisting on more could not push it.
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        holder.addSubview(pane.view)
        let width = pane.view.widthAnchor.constraint(equalToConstant: 300)
        width.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            width,
            pane.view.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            pane.view.topAnchor.constraint(equalTo: holder.topAnchor),
            pane.view.bottomAnchor.constraint(equalTo: holder.bottomAnchor)
        ])
        // Loading the view starts a listing of its own, whose notice this one replaces.
        let short = pane.beginOpening("nas")
        holder.layoutSubtreeIfNeeded()
        let list = pane.scrollView.frame
        #expect(pane.view.frame.width == 300)
        pane.endOpening(short)

        let long = String(repeating: "A long archive name ", count: 12) + ".zip"
        pane.showOpening(pane.beginOpening(long))
        holder.layoutSubtreeIfNeeded()

        #expect(!pane.openingSpinner.isHidden)
        #expect(pane.scrollView.frame == list)
        #expect(pane.view.frame.width == 300)
        let spinner = pane.openingSpinner.convert(pane.openingSpinner.bounds, to: pane.view)
        let label = pane.statusLabel.convert(pane.statusLabel.bounds, to: pane.view)
        #expect(spinner.minX >= 8)
        #expect(spinner.maxX <= label.minX)
        #expect(label.maxX <= 300 - 8)
        #expect(label.minY <= spinner.minY && spinner.maxY <= label.maxY)
    }
}
