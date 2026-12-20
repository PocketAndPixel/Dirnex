import Foundation
import Testing

@testable import DirnexCore

/// A film this account can't write (PLAN.md §M46 ▸ Slice 4, the app pass). The in-place write is refused
/// when it opens the film; the whole-file rewrite would replace it through its folder, so it is refused
/// first, before Save asks about it and before the job writes a byte.
@Suite("Matroska save of a read-only film")
struct MatroskaReadOnlySaveTests {
    private static func film(in tree: TempTree) throws -> String {
        let path = tree.path("film.mkv")
        try MatroskaEditFixture().data.write(to: URL(fileURLWithPath: path))
        return path
    }

    private static func setMode(_ mode: Int, of path: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: path)
    }

    @Test(
        "A film that can't be written in place is not written whole either, nor offered the rewrite"
    )
    func readOnlyNotRewritten() throws {
        let tree = try TempTree()
        defer { tree.cleanup() }
        let path = try Self.film(in: tree)
        let original = FileManager.default.contents(atPath: path)
        var edited = try MatroskaMetadata(
            MatroskaFile(source: FileByteSource(url: URL(fileURLWithPath: path)))
        )
        edited.title = String(repeating: "t", count: 500)
        try Self.setMode(0o444, of: path)
        defer { try? Self.setMode(0o644, of: path) }
        let refused = MatroskaMetadataSave.Failure.failed(.fromErrno(EACCES, path: .local(path)))

        let inPlace = MatroskaMetadataSave.saveInPlace(edited, toFileAt: path, expecting: nil)
        #expect(inPlace == .failure(refused))
        var written: UInt64 = 0
        let outcome = MatroskaMetadataSave.rewrite(
            edited,
            fileAt: path,
            expecting: nil,
            undoCopy: { nil },
            progress: { done, _ in
                written = done
                return true
            }
        )
        #expect(outcome == .failure(refused))
        #expect(written == 0, "refused before the copy, not by the swap after it")
        #expect(FileManager.default.contents(atPath: path) == original)
        #expect(try FileManager.default.contentsOfDirectory(atPath: tree.root.path) == ["film.mkv"])
    }
}
