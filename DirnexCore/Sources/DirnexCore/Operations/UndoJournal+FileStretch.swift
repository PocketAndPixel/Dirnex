import Foundation

/// Applying ``UndoStep/restoreFileStretch(file:patches:stretch:expected:restored:)`` (PLAN.md §M46 ▸
/// Slice 7).
extension UndoJournal {
    /// Write a file's stretch and patches back, inside one coordinated write as the edit was.
    ///
    /// Refused unless the file is the one the edit or the last undo left, to the nanosecond, and holds
    /// the bytes the patches expect and the outgoing stretch, byte for byte: anything else means
    /// something wrote to it since, and undo keeps the newer file over completing the reversal, as every
    /// other step does. A copy missing from the undo store refuses it too, before anything is written.
    static func restoreFileStretch(
        _ file: VFSPath,
        patches: [FilePatch],
        stretch: FileStretch,
        stamps: (expected: FileStamp, restored: FileStamp),
        failures: inout [OperationItemFailure]
    ) {
        let (expected, restored) = stamps
        let name = file.lastComponent
        guard let incoming = kept(stretch.incoming), let outgoing = kept(stretch.outgoing) else {
            failures.append(
                .init(path: file, error: .unsupported(.archiveUndoCopyUnavailable(archive: name)))
            )
            return
        }
        // A kept copy that no longer fits the file it was kept for is a store that changed under us.
        let length = UInt64(max(expected.byteSize, 0))
        let reach = stretch.offset + UInt64(outgoing.count)
        guard reach <= length, incoming.count == outgoing.count || reach == length else {
            failures.append(
                .init(path: file, error: .unsupported(.archiveChangedSinceRewrite(archive: name)))
            )
            return
        }
        let edit = FileSpliceEdit(
            patches: patches,
            offset: stretch.offset,
            old: outgoing,
            new: incoming,
            fileLength: length
        )
        let outcome = CoordinatedFileWrite.run(file.path) { path -> VFSError? in
            guard expected.matchesFile(at: path), FileSpliceWrite.holdsOriginals(
                of: edit,
                fileAt: path
            )
            else { return .unsupported(.archiveChangedSinceRewrite(archive: name)) }
            do throws(InPlaceWriteFailure) {
                try FileSpliceWrite.apply(edit, toFileAt: path, modified: restored.modification)
                return nil
            } catch {
                return .fromErrno(error.code, path: file)
            }
        }
        guard let outcome else {
            failures.append(
                .init(path: file, error: .unsupported(.fileHeldByAnotherApp(name: name)))
            )
            return
        }
        if let error = outcome { failures.append(.init(path: file, error: error)) }
    }

    /// The bytes the undo store keeps at `path`, empty for none, `nil` when the copy is gone.
    private static func kept(_ path: VFSPath?) -> Data? {
        guard let path else { return Data() }
        return FileManager.default.contents(atPath: path.path)
    }
}
