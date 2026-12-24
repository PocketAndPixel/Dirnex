import Foundation
import Testing

@testable import DirnexCore

/// A permanent delete takes everything it can and names the first item that stayed (Oleg's rule,
/// 2026-12-24), over the real syscalls on `chflags uchg` and `chmod` fixtures.
@Suite("Local delete, as much as possible")
struct LocalBackendDeleteTests {
    private let backend = LocalBackend()

    private func refusal(_ item: VFSPath, _ refusedBy: PermissionRefusal) -> VFSError {
        .permissionDenied(item, refusedBy: refusedBy)
    }

    private func lock(_ path: String) { #expect(chflags(path, UInt32(UF_IMMUTABLE)) == 0) }

    private func left(in tree: TempTree) -> [String] {
        ((FileManager.default.enumerator(atPath: tree.root.path)?.allObjects as? [String]) ?? []).sorted(
        )
    }

    /// What is inside a locked folder stays with it. Without the check the pass empties `sub`, which
    /// is not locked itself, and only then finds it cannot remove it.
    @Test("a locked folder stays whole and everything beside it goes")
    func lockedFolderInside() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let folder = try tree.makeDir("top/folder1/sub")
        try tree.writeFile("top/folder1/sub/kept.txt", contents: "k")
        try tree.makeDir("top/free/deep")
        try tree.writeFile("top/free/deep/a.txt", contents: "a")
        for name in ["0.txt", "m.txt", "z.txt"] { try tree.writeFile("top/\(name)", contents: "x") }
        lock((folder as NSString).deletingLastPathComponent)

        let item = tree.vfsPath("top/folder1")
        #expect(throws: refusal(item, .locked(item))) {
            try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        }
        #expect(left(in: tree) == [
            "top", "top/folder1", "top/folder1/sub", "top/folder1/sub/kept.txt"
        ])
    }

    @Test("a locked file deep inside keeps only the folders above it")
    func lockedFileDeepInside() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        try tree.makeDir("top/a/b")
        for name in ["top/a/b/0.txt", "top/a/b/z.txt", "top/a/c.txt", "top/d.txt"] {
            try tree.writeFile(name, contents: "x")
        }
        try lock(tree.writeFile("top/a/b/locked.txt", contents: "l"))

        let item = tree.vfsPath("top/a/b/locked.txt")
        #expect(throws: refusal(item, .locked(item))) {
            try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        }
        #expect(left(in: tree) == ["top", "top/a", "top/a/b", "top/a/b/locked.txt"])
    }

    /// Cocoa resolves the links on the way to the folder it is given, and the pane does not.
    @Test("a folder reached through a link names what stayed as the pane spells it")
    func reachedThroughALink() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let real = try tree.makeDir("real")
        try tree.makeDir("real/top")
        try lock(tree.writeFile("real/top/locked.txt", contents: "l"))
        try FileManager.default.createSymbolicLink(
            atPath: tree.path("link"),
            withDestinationPath: real
        )

        let top = tree.vfsPath("link/top")
        let outcome = DeletePass.run([top], using: backend, permanent: true)
        #expect(outcome.failures.first?.error.path == tree.vfsPath("link/top/locked.txt"))
        #expect(outcome.failures.first?.refusedName == "top/locked.txt")
    }

    /// Two locked items give one error, for one of them. Which comes first is the disk's order.
    @Test("with several locked items the first is the one named")
    func severalLockedItems() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        for name in ["folder1", "folder2"] { try lock(tree.makeDir("top/\(name)")) }
        try tree.writeFile("top/free.txt", contents: "f")

        let error = #expect(throws: VFSError.self) {
            try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        }
        let items = ["top/folder1", "top/folder2"].map { tree.vfsPath($0) }
        #expect(items.map { refusal($0, .locked($0)) }.contains { $0 == error })
        #expect(left(in: tree) == ["top", "top/folder1", "top/folder2"])
    }

    /// The item that was refused, not the folder above it, which is refused too for not being empty.
    @Test("a refusal that is not a lock names its item, and the rest still goes")
    func modeRefusalInside() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let closed = try tree.makeDir("top/closed")
        try tree.writeFile("top/closed/a.txt", contents: "a")
        for name in ["0.txt", "z.txt"] { try tree.writeFile("top/\(name)", contents: "x") }
        #expect(chmod(closed, 0o500) == 0)
        defer { chmod(closed, 0o755) }

        #expect(throws: refusal(tree.vfsPath("top/closed/a.txt"), .itemPermissions)) {
            try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        }
        #expect(left(in: tree) == ["top", "top/closed", "top/closed/a.txt"])
    }

    /// The pane can be inside a locked folder. The item could be emptied and not removed, so it is
    /// left as it was.
    @Test("an item in a locked folder is left whole")
    func itemInALockedFolder() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let folder = try tree.makeDir("frozen")
        try tree.makeDir("frozen/sub")
        try tree.writeFile("frozen/sub/a.txt", contents: "a")
        lock(folder)

        let sub = tree.vfsPath("frozen/sub")
        #expect(throws: refusal(sub, .locked(tree.vfsPath("frozen")))) {
            try backend.removeAsMuchAsPossible(at: sub)
        }
        #expect(left(in: tree) == ["frozen", "frozen/sub", "frozen/sub/a.txt"])
    }

    // MARK: - A folder whose permissions keep it

    /// The rule macOS itself puts on Documents, Desktop and the rest of a home folder.
    private func denyDelete(_ path: String) throws {
        let chmod = Process()
        chmod.executableURL = URL(fileURLWithPath: "/bin/chmod")
        chmod.arguments = ["+a", "everyone deny delete", path]
        try chmod.run()
        chmod.waitUntilExit()
        #expect(chmod.terminationStatus == 0)
    }

    /// Everything in it could be deleted, and was, before the folder itself was refused.
    @Test("a folder that may not be deleted stays whole and everything beside it goes")
    func protectedFolderInside() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let folder = try tree.makeDir("top/kept")
        try tree.makeDir("top/kept/sub")
        try tree.makeDir("top/free/deep")
        for name in ["kept/a.txt", "kept/sub/b.txt", "free/deep/c.txt", "0.txt", "z.txt"] {
            try tree.writeFile("top/\(name)", contents: "x")
        }
        try denyDelete(folder)

        let item = tree.vfsPath("top/kept")
        #expect(throws: refusal(item, .itemPermissions)) {
            try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        }
        #expect(left(in: tree) == [
            "top", "top/kept", "top/kept/a.txt", "top/kept/sub", "top/kept/sub/b.txt"
        ])
    }

    @Test("the folder asked for stays whole when it may not be deleted itself")
    func protectedFolderItself() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        try denyDelete(tree.makeDir("Documents"))
        try tree.writeFile("Documents/a.txt", contents: "a")

        let folder = tree.vfsPath("Documents")
        #expect(throws: refusal(folder, .itemPermissions)) {
            try backend.removeAsMuchAsPossible(at: folder)
        }
        #expect(left(in: tree) == ["Documents", "Documents/a.txt"])
    }

    /// The mode's way to the same thing: `sub` can be written to, and the folder it is in cannot.
    @Test("a folder in one that can't be written to stays whole, asked for or met on the way")
    func folderInAReadOnlyFolder() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let closed = try tree.makeDir("top/closed")
        try tree.makeDir("top/closed/sub")
        try tree.writeFile("top/closed/sub/a.txt", contents: "a")
        try tree.writeFile("top/free.txt", contents: "f")
        #expect(chmod(closed, 0o555) == 0)
        defer { chmod(closed, 0o755) }

        let sub = tree.vfsPath("top/closed/sub")
        for (asked, stays) in [("top/closed/sub", ["top/free.txt"]), ("top", [])] {
            #expect(throws: refusal(sub, .itemPermissions)) {
                try backend.removeAsMuchAsPossible(at: tree.vfsPath(asked))
            }
            #expect(left(in: tree) == [
                "top", "top/closed", "top/closed/sub", "top/closed/sub/a.txt"
            ] + stays)
        }
    }

    /// Read-only is not protected: its own folder decides whether it goes.
    @Test("an empty read-only folder still goes")
    func emptyReadOnlyFolder() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        #expect(try chmod(tree.makeDir("top/empty"), 0o555) == 0)

        try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        #expect(left(in: tree).isEmpty)
    }

    @Test("with nothing in the way it all goes, and a link's target stays")
    func nothingInTheWay() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let target = try tree.makeDir("target")
        try tree.writeFile("target/t.txt", contents: "t")
        let inside = try tree.makeDir("top/in")
        try FileManager.default.createSymbolicLink(
            atPath: inside + "/link",
            withDestinationPath: target
        )

        try backend.removeAsMuchAsPossible(at: tree.vfsPath("top"))
        #expect(left(in: tree) == ["target", "target/t.txt"])
    }

    @Test("an item that is not there says so")
    func missingItem() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let gone = tree.vfsPath("gone")
        #expect(throws: VFSError.notFound(gone)) { try backend.removeAsMuchAsPossible(at: gone) }
    }

    // MARK: - Through the delete pass

    /// The failure keeps the item that was asked for, which is what says whose row stays, while its
    /// error and its name are about what refused.
    @Test("a permanent pass reports the item asked for and names what stayed inside")
    func permanentPass() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        try tree.makeDir("top/a")
        try tree.writeFile("top/free.txt", contents: "f")
        try tree.writeFile("plain.txt", contents: "p")
        try lock(tree.writeFile("top/a/locked.txt", contents: "l"))

        let asked = [tree.vfsPath("top"), tree.vfsPath("plain.txt")]
        let outcome = DeletePass.run(asked, using: backend, permanent: true)
        #expect(outcome.failures.map(\.path) == [tree.vfsPath("top")])
        #expect(outcome.failures.first?.refusedName == "top/a/locked.txt")
        #expect(outcome.deleted(from: asked) == [tree.vfsPath("plain.txt")])
        #expect(left(in: tree) == ["top", "top/a", "top/a/locked.txt"])
    }

    @Test("a refusal of the item itself, or one that names nothing, keeps the item's own name")
    func refusedNameOfTheItemItself() {
        let asked = VFSPath.local("/Users/jane/Projects")
        let sibling = VFSPath.local("/Users/jane/Projects 2/a.txt")
        let errors: [VFSError] = [
            .permissionDenied(asked), .permissionDenied(sibling), .unsupported(.removeItem)
        ]
        for error in errors {
            #expect(OperationItemFailure(path: asked, error: error).refusedName == "Projects")
        }
    }
}
