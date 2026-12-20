import Foundation
import Testing

@testable import DirnexCore

/// Songs written to disk for a save (PLAN.md §M46 ▸ Slice 6).
extension SoundEditFixture {
    static func write(_ data: Data, in tree: TempTree, name: String) throws -> String {
        let path = tree.path(name)
        try data.write(to: URL(fileURLWithPath: path))
        return path
    }

    static func contents(_ path: String) -> Data? {
        FileManager.default.contents(atPath: path)
    }

    static func store(in tree: TempTree) throws -> ArchiveUndoStore {
        ArchiveUndoStore(root: URL(fileURLWithPath: try tree.makeDir("store")))
    }

    static func retitled(atPath path: String, _ title: String) throws -> SoundMetadata {
        var edited = try metadata(try #require(contents(path)))
        edited.title = title
        return edited
    }
}
