import Foundation

@testable import DirnexCore

extension UndoRecord {
    /// A New Folder that made one folder. The app builds its records with ``newFolders(_:date:)``, which
    /// answers `nil` for a command that made nothing; a test names its one folder outright.
    static func newFolder(at path: VFSPath, date: Date = Date()) -> UndoRecord {
        UndoRecord(label: .newFolder, date: date, steps: [.removeCreatedFolder(path)])
    }
}
