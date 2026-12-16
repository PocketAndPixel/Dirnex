import Foundation

/// Saving an edit of a Matroska or WebM file's metadata (PLAN.md §M46 ▸ Slice 4).
///
/// **In place**, which is almost every edit: the file's size and modification time are checked against
/// what was read, the head is planned again from the file as it is, the patches are written, and the
/// file is read back. Only a file that reads as the edit asked, with everything else as it was, counts
/// as saved; any other is given its old bytes back. All of it runs inside one coordinated write
/// (`CoordinatedFileWrite`), so an app with the film open hears of it. The undo step holds the patches
/// that put the old bytes back.
///
/// **Rewritten**, when the head has no room and the user has said yes: the new file is written beside
/// the old one and read back, then takes its place by `FileManager.replaceItemAt`, which keeps the
/// file's tags, extended attributes, permissions and creation date. The old file goes to the undo
/// store first, as an archive does before a rewrite.
///
/// Either way the modification date moves, as with any write (Oleg, 2026-12-16), so Synchronize sees
/// the edit.
public enum MatroskaMetadataSave {
    public enum Failure: Error, Equatable {
        /// The file's size or modification time is not what was read. Nothing was written.
        case changedSinceRead
        /// The file no longer reads as Matroska.
        case unreadable
        /// The edit cannot be written, for this reason. Nothing was written.
        case refused(MatroskaEditRefusal)
        /// An app with the file open did not let go of it in time. Nothing was written.
        case heldByAnotherApp
        /// The file did not read back as the edit asked, and was given its old bytes back.
        case notReadBack
        /// A write failed; the file was given its old bytes back.
        case failed(VFSError)
        /// The rewrite was stopped. The file is as it was.
        case cancelled
    }

    public enum Outcome: Equatable, Sendable {
        /// The edit changes nothing in the file, so nothing was written.
        case unchanged
        /// The edit landed. `undo` reverses it, `nil` where the old file could not be kept.
        case saved(undo: UndoStep?)
        /// The head has no room for the edit, so nothing was written: the user is asked about a rewrite.
        case needsRewrite
    }

    /// What saving `edited` into the file at `path` would take, read now, for the panel to say before
    /// Save. Blocking; it reads the file's head.
    public static func plan(_ edited: MatroskaMetadata, fileAt path: String) throws -> MatroskaEditPlan {
        let file = try MatroskaFile(source: FileByteSource(url: URL(fileURLWithPath: path)))
        return try MatroskaEditPlan(edited, for: file)
    }

    // MARK: - In place

    /// Saves `edited` into the file at `path` in place. `witness` is the file as it was read, `nil` to
    /// skip that check. Blocking; call it off the main thread.
    public static func saveInPlace(
        _ edited: MatroskaMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?
    ) -> Result<Outcome, Failure> {
        saveInPlace(edited, toFileAt: path, expecting: witness, writer: FilePatchWrite.writeAll)
    }

    /// `saveInPlace`, with the writer a test can make fail partway.
    static func saveInPlace(
        _ edited: MatroskaMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        writer: @escaping FilePatchWrite.Writer
    ) -> Result<Outcome, Failure> {
        let outcome = CoordinatedFileWrite.run(path) { path -> Result<Outcome, Failure> in
            if let witness, !witness.matchesFile(at: path) { return .failure(.changedSinceRead) }
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
                  let file = try? MatroskaFile(source: source)
            else { return .failure(.unreadable) }
            let plan: MatroskaEditPlan
            do {
                plan = try MatroskaEditPlan(edited, for: file)
            } catch let refusal as MatroskaEditRefusal {
                return .failure(.refused(refusal))
            } catch {
                return .failure(.unreadable)
            }
            switch plan {
            case .unchanged: return .success(.unchanged)
            case .rewrite:
                if let refusal = writeRefusal(at: path) { return .failure(refusal) }
                return .success(.needsRewrite)
            case let .inPlace(patches):
                return write(
                    patches,
                    to: path,
                    edited: edited,
                    original: file,
                    writer: writer
                )
            }
        }
        return outcome ?? .failure(.heldByAnotherApp)
    }

    private static func write(
        _ patches: [FilePatch],
        to path: String,
        edited: MatroskaMetadata,
        original: MatroskaFile,
        writer: FilePatchWrite.Writer
    ) -> Result<Outcome, Failure> {
        guard let before = FileStamp.current(ofFileAt: path) else { return .failure(.unreadable) }
        guard FilePatchWrite.holdsOriginals(of: patches, fileAt: path) else { return .failure(
            .changedSinceRead
        ) }
        do {
            try FilePatchWrite.apply(patches, toFileAt: path, writer: writer)
        } catch {
            return .failure(.failed(VFSError.fromErrno(error.code, path: .local(path))))
        }
        let reread = (try? FileByteSource(url: URL(fileURLWithPath: path))).flatMap { try? MatroskaFile(
            source: $0
        ) }
        guard let reread, readsAsEdited(reread, edited: edited, original: original, inPlace: true),
              let after = FileStamp.current(ofFileAt: path)
        else {
            try? FilePatchWrite.apply(patches.inverse, toFileAt: path, modified: before.modification)
            return .failure(.notReadBack)
        }
        return .success(.saved(undo: .restorePatchedFile(
            file: .local(path),
            patches: patches.inverse,
            expected: after,
            restored: before
        )))
    }

    // MARK: - Reading back

    /// Whether `file` reads as `original` given the metadata `edited`, with nothing else changed. An edit
    /// in place leaves every element past the head where it was, so the clusters, and cues and tags past
    /// the head, have to be found where they were.
    static func readsAsEdited(
        _ file: MatroskaFile,
        edited: MatroskaMetadata,
        original: MatroskaFile,
        inPlace: Bool
    ) -> Bool {
        guard MatroskaMetadata(file).normalized == edited.normalized,
              file.container == original.container,
              masked(file.info) == masked(original.info),
              file.tracks.map(masked) == original.tracks.map(masked)
        else { return false }
        guard inPlace else { return true }
        let head = original.firstClusterOffset
        guard file.firstClusterOffset == head,
              unmoved(file.cuesOffset, original.cuesOffset, headEnd: head),
              unmoved(file.tagsOffset, original.tagsOffset, headEnd: head)
        else { return false }
        // Tags in the head, as FFmpeg writes them, may have been packed along with Tracks: then what
        // they say is read again, which is a few kilobytes.
        return file.tagsOffset == original.tagsOffset
            || (try? file.trackStatistics()) == (try? original.trackStatistics())
    }

    /// Whether an element an edit in place leaves alone is where it should be: where it was, for one
    /// past the head, which such an edit never moves; anywhere in the head, for one in it, which the
    /// edit may have packed.
    private static func unmoved(_ offset: UInt64?, _ was: UInt64?, headEnd: UInt64?) -> Bool {
        if offset == was { return true }
        guard let offset, let was, let headEnd else { return false }
        return offset < headEnd && was < headEnd
    }

    /// The segment's information with what an edit changes taken out.
    private static func masked(_ info: MatroskaInfo) -> MatroskaInfo {
        var info = info
        info.title = nil
        return info
    }

    /// A track with what an edit changes taken out.
    private static func masked(_ track: MatroskaTrack) -> MatroskaTrack {
        var track = track
        track.name = nil
        track.language = ""
        track.isDefault = false
        track.isForced = false
        track.isCommentary = false
        track.isHearingImpaired = false
        return track
    }
}
