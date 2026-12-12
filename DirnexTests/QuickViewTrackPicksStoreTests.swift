import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Where the picks are kept, and which surfaces keep them there (PLAN.md §M45 ▸ Slice 9).
@Suite("Quick View ▸ the store of tracks picked")
@MainActor
struct QuickViewTrackPicksStoreTests {
    @Test("the store reads back what was picked, and writes nothing while nothing has been")
    func persistence() {
        let defaults = ScratchDefaults.fresh()
        let store = QuickViewTrackPicksStore(defaults: defaults)
        #expect(store.picks == MediaTrackPicks())
        store.picks = MediaTrackPicks()
        #expect(defaults.object(forKey: QuickViewTrackPicksStore.key) == nil)
        let picks = MediaTrackPicks(
            sound: SoundPick(language: "en", name: "Original"),
            subtitle: .track(language: "ru", kind: .forced, name: "Studio A")
        )
        store.picks = picks
        #expect(QuickViewTrackPicksStore(defaults: defaults).picks == picks)
        store.picks.subtitle = .off
        #expect(QuickViewTrackPicksStore(defaults: defaults).picks.subtitle == .off)
        // Something else under the key reads as nothing picked.
        defaults.set(3, forKey: QuickViewTrackPicksStore.key)
        #expect(QuickViewTrackPicksStore(defaults: defaults).picks == MediaTrackPicks())
    }

    @Test("a pane's Quick View keeps its picks with the app's, and one left alone does not")
    func paneKeepsPicks() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try tree.write("notes.txt", contents: "hello\n")
        let panes = try QuickViewPaneSplit()
        let caption = QuickViewCaption(name: url.lastPathComponent, position: 1, count: 1)
        panes.right.showQuickViewPreview(of: url, style: .default, caption: caption)
        let preview = try #require(panes.right.quickViewPreview)
        #expect(preview.trackPicks === QuickViewTrackPicksStore.standard)
        #expect(preview.ensureMediaView().trackPicks === QuickViewTrackPicksStore.standard)
        #expect(QuickViewMediaView().trackPicks !== QuickViewTrackPicksStore.standard)
    }
}
