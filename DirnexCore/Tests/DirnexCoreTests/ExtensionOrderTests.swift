import Foundation
import Testing

@testable import DirnexCore

/// Sort by Extension (PLAN.md §M47 ▸ Slice 2): what a group is, and which folders are in one.
@Suite("Sort by extension")
struct ExtensionOrderTests {
    private func entry(_ name: String, _ kind: FileEntry.Kind = .file, hidden: Bool = false) -> FileEntry {
        FileEntry(
            path: .local("/test/\(name)"),
            name: name,
            kind: kind,
            byteSize: 0,
            modificationDate: Date(timeIntervalSince1970: 0),
            creationDate: Date(timeIntervalSince1970: 0),
            isHidden: hidden,
            permissions: 0o644,
            inode: 0,
            symlinkTargetKind: kind == .symlink ? .directory : nil
        )
    }

    private func names(
        _ entries: [FileEntry],
        ascending: Bool = true,
        directoriesFirst: Bool = true
    ) -> [String] {
        DirectoryModel(
            listing: DirectoryListing(path: .local("/test"), entries: entries),
            sort: FileSort(
                key: .fileExtension, ascending: ascending, directoriesFirst: directoriesFirst
            )
        ).visibleEntries.map(\.name)
    }

    @Test("one extension in two cases is one group")
    func caseDoesNotMatter() {
        let listed = names(["c.jpg", "a.JPG", "E.nef", "b.jpg", "d.NEF"].map { entry($0) })
        #expect(listed == ["a.JPG", "b.jpg", "c.jpg", "d.NEF", "E.nef"])
    }

    @Test("a file without an extension comes before the rest, and only the last extension counts")
    func noExtensionFirst() {
        let listed = names(["b.gz", "README", "a.tar.gz", "Makefile", "z.7z"].map { entry($0) })
        #expect(listed == ["Makefile", "README", "z.7z", "a.tar.gz", "b.gz"])
    }

    @Test("a dot in a folder's name is not an extension")
    func foldersGoByName() {
        let folders = ["2024.03.01", "v1.10", "2024.01.15", "plain", "2024.02.10", "v1.2"]
        #expect(names(folders.map { entry($0, .directory) }) == [
            "2024.01.15", "2024.02.10", "2024.03.01", "plain", "v1.2", "v1.10"
        ])
    }

    @Test("packages keep together, after the plain folders and before the files")
    func packagesHaveOne() {
        let listed = names([
            entry("Zed.app", .directory), entry("Notes.txt"), entry("Utilities", .directory),
            entry("Able.app", .directory), entry("Beta.2", .directory), entry("Link.app", .symlink)
        ])
        #expect(listed == ["Beta.2", "Utilities", "Able.app", "Link.app", "Zed.app", "Notes.txt"])
    }

    @Test("descending turns the groups and the names in them, and leaves the folders first")
    func descending() {
        let entries = [
            entry("a.txt"), entry("b.txt"), entry("c.gif"), entry("one", .directory),
            entry("two", .directory)
        ]
        #expect(names(entries, ascending: false) == ["two", "one", "b.txt", "a.txt", "c.gif"])
    }

    @Test("without folders first, a folder is among the items that have no extension")
    func foldersNotFirst() {
        let entries = [
            entry("b.txt"),
            entry("m", .directory),
            entry("LICENSE"),
            entry("v1.2", .directory)
        ]
        #expect(names(entries, directoriesFirst: false) == ["LICENSE", "m", "v1.2", "b.txt"])
    }

    @Test("hidden files and the text filter work as in any other order")
    func hiddenAndFilter() {
        var model = DirectoryModel(
            listing: DirectoryListing(path: .local("/test"), entries: [
                entry("b.txt"), entry(".hidden.gif", hidden: true), entry("bar.gif"), entry("a.gif")
            ]),
            sort: FileSort(key: .fileExtension)
        )
        #expect(model.visibleEntries.map(\.name) == ["a.gif", "bar.gif", "b.txt"])
        model.filter = "b"
        #expect(model.visibleEntries.map(\.name) == ["bar.gif", "b.txt"])
    }
}
