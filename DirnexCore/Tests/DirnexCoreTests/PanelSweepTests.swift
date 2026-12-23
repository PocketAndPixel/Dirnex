import Foundation
import Testing

@testable import DirnexCore

/// The marks a rectangle drawn over the pane makes (PLAN.md §M47 Slice 5). Which rows it covers is
/// `GridGeometryTests`.
@Suite("Marking with a rectangle")
struct PanelSweepTests {
    /// `a` to `f`, and `.hidden`, which is listed and not shown.
    private func panel() -> Panel {
        let names = ["a", "b", "c", "d", "e", "f", ".hidden"]
        let entries = names.map { name in
            FileEntry(
                path: .local("/dir/\(name)"), name: name, kind: .file, byteSize: 0,
                modificationDate: Date(timeIntervalSince1970: 0),
                creationDate: Date(timeIntervalSince1970: 0),
                isHidden: name.hasPrefix("."), permissions: 0o644, inode: 0
            )
        }
        return Panel(model: DirectoryModel(
            listing: DirectoryListing(path: .local("/dir"), entries: entries),
            sort: FileSort(key: .name, ascending: true, directoriesFirst: false)
        ))
    }

    private func marked(_ panel: Panel) -> [String] { panel.selectedEntries.map(\.name) }

    @Test("it marks what it covers on top of the marks there were, and the cursor stays")
    func marksOnTop() {
        var subject = panel()
        subject.toggleMark(at: 5)
        subject.moveCursor(to: 4)
        let base = subject.selection
        subject.markSweep(over: [0, 1, 3], base: base, flipping: false)
        #expect(marked(subject) == ["a", "b", "d", "f"])
        #expect(subject.cursor == 4)
        // One that covers a file marked before leaves it marked.
        subject.markSweep(over: [5], base: base, flipping: false)
        #expect(marked(subject) == ["f"])
    }

    @Test("a file the rectangle lets go of is as it was before")
    func lettingGo() {
        var subject = panel()
        subject.toggleMark(at: 1)
        let base = subject.selection
        for flipping in [false, true] {
            subject.markSweep(over: [0, 1, 2, 3], base: base, flipping: flipping)
            subject.markSweep(over: [0], base: base, flipping: flipping)
            #expect(marked(subject) == ["a", "b"])
            subject.markSweep(over: [], base: base, flipping: flipping)
            #expect(marked(subject) == ["b"])
        }
    }

    @Test("flipping unmarks what was marked and marks the rest of what it covers")
    func flips() {
        var subject = panel()
        subject.toggleMark(at: 1)
        subject.toggleMark(at: 4)
        subject.markSweep(over: [0, 1, 2], base: subject.selection, flipping: true)
        #expect(marked(subject) == ["a", "c", "e"])
    }

    @Test("rows past the last file mark nothing, a hidden one included")
    func pastTheEnd() {
        var subject = panel()
        subject.markSweep(over: IndexSet(5...40), base: [], flipping: false)
        #expect(marked(subject) == ["f"])
        #expect(subject.selectionCount == 1)
    }
}
