import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// The Metadata tab's link to Get Info (PLAN.md §M46 ▸ Slice 12): what it says, what a click on it does,
/// which files the window offers it for, the tab Get Info then opens on, and where the header puts a film's
/// playback readout once "1 Media · 2 Metadata" sits at its leading edge.
@Suite("Quick View ▸ the Metadata tab's link to Get Info")
@MainActor
struct QuickViewDetailsLinkTests {
    // MARK: - The link

    @Test("a click on the link is handed to the window, and a click on any other link is not taken")
    func clickFollowsTheLink() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("photo.png")
        try QuickViewDetailsProbe.writePicture(to: url, width: 8, height: 4)
        var follows = 0
        let preview = QuickViewDetailsProbe.surface(offersLink: true) { follows += 1 }
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)

        let storage = try #require(details.textView.textStorage)
        let title = QuickViewDetailsView.Link.edit.title
        let range = (storage.string as NSString).range(of: title)
        try #require(range.location != NSNotFound, "no “\(title)” in \(storage.string)")
        let address = storage.attribute(.link, at: range.location, effectiveRange: nil) as? URL
        #expect(address == QuickViewDetailsView.linkURL)

        let linkURL = try #require(QuickViewDetailsView.linkURL)
        #expect(details.textView(details.textView, clickedOnLink: linkURL, at: range.location))
        #expect(follows == 1)
        let elsewhere = try #require(URL(string: "https://example.com"))
        #expect(!details.textView(details.textView, clickedOnLink: elsewhere, at: 0))
        #expect(follows == 1)
    }

    @Test("Edit… and Get Info are two different words")
    func titles() {
        #expect(QuickViewDetailsView.Link.edit.title != QuickViewDetailsView.Link.show.title)
        #expect(!QuickViewDetailsView.Link.show.title.isEmpty)
    }

    // MARK: - Which files the window offers it for

    /// The ⌃Q surface sits in the covered pane, so it asks its host, which answers for the active pane.
    @Test("the pane's surface asks its window whether to offer the link, and hands the click to it")
    func paneSurfaceAsksTheWindow() throws {
        let hosted = windowedPane()
        hosted.pane.showQuickViewPreview(of: nil, style: .default, caption: nil)
        let preview = try #require(hosted.pane.quickViewPreview)

        #expect(!preview.detailsActions.offersLink())
        hosted.host.quickViewOffersDetailsInfo = true
        #expect(preview.detailsActions.offersLink())
        preview.detailsActions.follow?()
        #expect(hosted.host.quickViewDetailsInfoShows == 1)
    }

    @Test(
        "a picture on this Mac gets the link; a folder, a text file, a link and a server's picture do not"
    )
    func paneOffersTheLinkForItsOwnFiles() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let photo = tree.root.appendingPathComponent("photo.png")
        try QuickViewDetailsProbe.writePicture(to: photo, width: 8, height: 4)
        let notes = try tree.write("notes.txt", contents: "x")
        let album = tree.root.appendingPathComponent("album", isDirectory: true)
        try FileManager.default.createDirectory(at: album, withIntermediateDirectories: true)
        let alias = tree.root.appendingPathComponent("alias.png")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: photo)
        let entries = try [photo, notes, album, alias].map { try LocalBackend().stat(
            at: .local($0.path)
        ) }

        let hosted = windowedPane(showing: entries, at: .local(tree.root.path))
        defer { hosted.window.contentViewController = nil }
        var offered: [String: Bool] = [:]
        for index in entries.indices {
            hosted.pane.panel.moveCursor(to: index)
            let name = try #require(hosted.pane.panel.currentEntry?.name)
            offered[name] = hosted.pane.quickViewDetailsEntry != nil
        }
        #expect(
            offered == ["photo.png": true, "notes.txt": false, "album": false, "alias.png": false]
        )

        let server = windowedPane(
            showing: [Handoff.remote("/srv/photo.png")],
            at: VFSPath(backend: Handoff.remoteID, path: "/srv")
        )
        server.pane.panel.moveCursor(to: 0)
        #expect(server.pane.panel.currentEntry?.name == "photo.png")
        #expect(server.pane.quickViewDetailsEntry == nil, "Get Info would describe the server's row")
    }

    // MARK: - Where Get Info opens

    @Test("Get Info from the link opens on the picture's Image tab, and otherwise on General")
    func getInfoOpensOnTheDetailsTab() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let photo = tree.root.appendingPathComponent("photo.png")
        try QuickViewDetailsProbe.writePicture(to: photo, width: 8, height: 4)

        let linked = try InfoPanelProbe.controller(for: photo)
        linked.opensOnDetailsTab = true
        let linkedTabs = try InfoPanelProbe.tabView(of: linked)
        #expect(linkedTabs.numberOfTabViewItems == 5)
        #expect(linkedTabs.selectedTabViewItem === linkedTabs.tabViewItems.last)

        let plain = try InfoPanelProbe.tabView(of: InfoPanelProbe.controller(for: photo))
        #expect(plain.selectedTabViewItem === plain.tabViewItems.first, "the negative control")

        // An item with no such tab opens on General, whoever asks.
        let notes = try InfoPanelProbe.controller(for: tree.write("notes.txt", contents: "x"))
        notes.opensOnDetailsTab = true
        let notesTabs = try InfoPanelProbe.tabView(of: notes)
        #expect(notesTabs.numberOfTabViewItems == 4)
        #expect(notesTabs.selectedTabViewItem === notesTabs.tabViewItems.first)
    }

    // MARK: - The header

    /// A film's styles take the leading edge the playback readout had to itself, so it moves after them;
    /// without styles it goes back, which is every film before this slice and a sound on a server.
    @Test(
        "a film's playback readout follows Media · Metadata, and keeps the edge when there are no styles"
    )
    func playbackFollowsTheStyles() throws {
        let hosted = try QuickViewCloseButtonTests.hosted(header: .pinned)
        var caption = QuickViewCaption(
            name: "clip.mkv",
            position: 1,
            count: 1,
            style: .source,
            styleKind: .details(.film)
        )
        caption.media = QuickViewMediaReadout(isPlaying: false, time: "0:00 / 1:00", facts: "64×64")
        hosted.preview.setCaption(caption)
        hosted.window.contentView?.layoutSubtreeIfNeeded()
        let header = try QuickViewCloseButtonTests.header(of: hosted.preview)
        let strip = QuickViewCloseButtonTests.laidOut(header.styleStrip)
        let playback = QuickViewCloseButtonTests.laidOut(header.playbackButton)
        #expect(!header.playbackButton.isHidden && strip.width > 0)
        #expect(playback.minX == strip.maxX + 10, "\(playback) after \(strip)")

        caption.style = nil
        hosted.preview.setCaption(caption)
        hosted.window.contentView?.layoutSubtreeIfNeeded()
        #expect(QuickViewCloseButtonTests.laidOut(header.playbackButton).minX == 12)
    }
}
