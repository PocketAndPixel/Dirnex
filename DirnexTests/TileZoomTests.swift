import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// ⌘+, ⌘− and ⌘0 on a grid, and the preference they share with Settings ▸ Panels (PLAN.md §M47 Slice
/// 6). What they do to a preview is `QuickViewZoomKeysTests`.
@MainActor
@Suite("The keys that size a grid's tiles", .serialized)
struct TileZoomTests {
    // MARK: - The preference

    @Test("the size is saved, starts at the standard one, and is announced once for each change")
    func preference() {
        let defaults = ScratchDefaults.fresh()
        let preferences = AppPreferences(defaults: defaults)
        #expect(preferences.tileSize == .standard)

        let posted = PostCount()
        let observer = NotificationCenter.default.addObserver(
            forName: AppPreferences.tileSizeDidChange, object: preferences, queue: nil
        ) { _ in posted.value += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        preferences.tileSize = .large
        preferences.tileSize = .large
        #expect(posted.value == 1)
        #expect(AppPreferences(defaults: defaults).tileSize == .large)

        defaults.set("enormous", forKey: "Dirnex.pref.tileSize")
        #expect(AppPreferences(defaults: defaults).tileSize == .standard)
    }

    @Test("the keys go through every size, stop at both ends, and ⌘0 goes back to the standard one")
    func steps() {
        let preferences = AppPreferences(defaults: ScratchDefaults.fresh())
        let zoom = TileZoom(preferences: preferences)
        #expect(!zoom.canResetZoom)
        while zoom.canZoom(.larger) { zoom.zoom(.larger) }
        #expect(preferences.tileSize == .extraLarge)
        zoom.zoom(.larger)
        #expect(preferences.tileSize == .extraLarge)
        #expect(zoom.canResetZoom)

        var sizes = [preferences.tileSize]
        while zoom.canZoom(.smaller) {
            zoom.zoom(.smaller)
            sizes.append(preferences.tileSize)
        }
        #expect(sizes == GridTileSize.allCases.reversed())
        zoom.resetZoom()
        #expect(preferences.tileSize == .standard)
        #expect(!zoom.canResetZoom)
    }

    // MARK: - Whose keys they are

    @Test("they are the tiles' only while a grid has the keyboard")
    func onlyAGridWithTheKeyboard() async throws {
        let fixture = PaneGridTests()
        let hosted = try await fixture.gridPane()
        let pane = hosted.pane
        try #require(hosted.window.firstResponder === pane.gridView)
        #expect(pane.tileZoom != nil)
        #expect(pane.tileZoom?.preferences === AppPreferences.shared)

        hosted.window.makeFirstResponder(nil)
        #expect(pane.tileZoom == nil)

        // The filter, the sidebar or the other pane; and then a name open for typing, inside the grid.
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 80, height: 22))
        try #require(hosted.window.contentView).addSubview(field)
        try #require(hosted.window.makeFirstResponder(field))
        #expect(pane.tileZoom == nil)
        pane.gridView.addSubview(field)
        try #require(hosted.window.makeFirstResponder(field))
        #expect(pane.tileZoom != nil)
        field.removeFromSuperview()

        pane.focusTable()
        try fixture.run("view.gridView", in: pane)
        try #require(hosted.window.firstResponder === pane.surface)
        #expect(pane.tileZoom == nil)
    }

    @Test("a preview takes them first, and so does Quick Look's panel")
    func aPreviewComesFirst() async throws {
        let hosted = try await PaneGridTests().gridPane()
        let preview = try QuickViewZoomFixtures.surface(width: 400, height: 400)
        func target(
            preview: QuickViewPreviewView? = nil, isQuickLookUp: Bool = false
        ) -> (any ZoomTarget)? {
            BrowserWindowController.zoomTarget(
                preview: preview, isQuickLookUp: isQuickLookUp, pane: hosted.pane
            )
        }
        #expect(target() is TileZoom)
        // It shows nothing it could zoom, and the keys are its own all the same.
        #expect(target(preview: preview) as? QuickViewPreviewView === preview)
        #expect(!preview.canZoom(.larger))
        #expect(target(isQuickLookUp: true) == nil)
        #expect(target(preview: preview, isQuickLookUp: true) as? QuickViewPreviewView === preview)
    }

    // MARK: - The pane follows

    @Test("a pane's tiles, `..` too, take the size of the preference that changed")
    func paneFollows() async throws {
        let hosted = try await PaneGridTests().gridPane()
        let pane = hosted.pane
        pane.surface.placeCursor(onRow: 1)
        let preferences = AppPreferences(defaults: ScratchDefaults.fresh())
        for size in [GridTileSize.extraLarge, .small] {
            preferences.tileSize = size
            pane.tileSizePreferenceChanged(
                Notification(name: AppPreferences.tileSizeDidChange, object: preferences)
            )
            #expect(pane.surface.iconSize == size.side)
            #expect(pane.surface.cursorRow == 1)
            for row in [0, 1, 2] {
                let picture = try #require(pane.gridView.tile(atRow: row)?.pictureView.image)
                #expect(picture.size == NSSize(width: size.side, height: size.side), "\(row)")
            }
        }
    }

    /// A pane of its own and not `gridPane()`, whose panes are taken off the notification.
    @Test("a pane hears of a change from the shared preferences, in a list too")
    func paneListens() async throws {
        let hosted = windowedPane(
            showing: PaneGridTests.entries, at: PaneGridTests.folder, backend: PaneGridTests.backend
        )
        let pane = hosted.pane
        try await settleUntil { pane.tabs[pane.activeTabIndex].hasLoaded }
        let shared = AppPreferences.shared.tileSize
        #expect(pane.gridView.tileSize == shared)
        let other = try #require(GridTileSize.allCases.first { $0 != shared })
        for isGrid in [false, true] {
            if isGrid {
                pane.focusTable()
                try PaneGridTests().run("view.gridView", in: pane)
            }
            #expect(pane.isGridInstalled == isGrid)
            pane.gridView.tileSize = other
            NotificationCenter.default.post(
                name: AppPreferences.tileSizeDidChange, object: AppPreferences.shared
            )
            #expect(pane.gridView.tileSize == shared, "grid: \(isGrid)")
        }
    }
}

/// How many times a notification arrived. Read on the main actor after a synchronous post.
private final class PostCount: @unchecked Sendable {
    var value = 0
}
