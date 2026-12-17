import Foundation

/// Saving an edit of an MP4's or a MOV's metadata (PLAN.md §M46 ▸ Slice 7): the title, and each track's
/// name, language and whether it is enabled.
///
/// Inside one coordinated write (`CoordinatedFileWrite`), the file's size and modification time are
/// checked against what was read, the edit is planned from the file as it is (`MP4FilmEdit`), and written
/// into the same file, so its inode, Finder tags, extended attributes, ACL and hard links stay
/// (`FileSpliceWrite`). Then it is read back: the bytes the plan wrote have to be where it put them, the
/// new `moov` where the plan put it, and the core's reader has to find the metadata as edited with
/// everything else as it was, every track's samples where they were. A file that reads any other way is
/// given its old bytes back.
///
/// **Undo.** Patches, which an edit that moves nothing writes, are journaled with their inverse
/// (`UndoStep.restorePatchedFile`). A stretch, which an edit that moves the header or bytes inside it
/// writes, has its two sides kept in the undo store (`UndoStep.restoreFileStretch`): megabytes, where a
/// copy of the film would be gigabytes.
///
/// The modification date moves, as with any write (Oleg, 2026-12-16), so Synchronize sees the edit.
public enum MP4FilmSave {
    public enum Failure: Error, Equatable {
        /// The file's size or modification time is not what was read. Nothing was written.
        case changedSinceRead
        /// The file could not be read as an MP4 or a MOV.
        case unreadable
        /// The edit cannot be written, for this reason. Nothing was written.
        case refused(MP4FilmEditRefusal)
        /// An app with the file open did not let go of it in time. Nothing was written.
        case heldByAnotherApp
        /// The file did not read back as the edit asked, and was given its old bytes back.
        case notReadBack
        /// A write failed; the file was given its old bytes back.
        case failed(VFSError)
    }

    public enum Outcome: Equatable, Sendable {
        /// The edit changes nothing in the file, so nothing was written.
        case unchanged
        /// The edit landed. `undo` reverses it, `nil` where the old bytes could not be kept.
        case saved(undo: UndoStep?)
    }

    /// Saves `edited` into the file at `path`. `witness` is the file as it was read, `nil` to skip that
    /// check. `undoCopy` says where a stretch's two sides are kept, `nil` for a save whose stretch cannot
    /// be undone. Blocking; call it off the main thread.
    public static func save(
        _ edited: MP4FilmMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?
    ) -> Result<Outcome, Failure> {
        save(
            edited,
            toFileAt: path,
            expecting: witness,
            undoCopy: undoCopy,
            writer: FilePatchWrite.writeAll
        )
    }

    /// `save`, with the writer a test can make fail partway.
    static func save(
        _ edited: MP4FilmMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?,
        writer: @escaping FilePatchWrite.Writer
    ) -> Result<Outcome, Failure> {
        // The undo step has to name the file the bytes went into, not a symlink to it.
        guard let resolved = ComparedFileSave.resolvedPath(path) else { return .failure(.unreadable) }
        let outcome = CoordinatedFileWrite.run(resolved) { resolved -> Result<Outcome, Failure> in
            if let witness, !witness.matchesFile(at: resolved) { return .failure(.changedSinceRead) }
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: resolved)),
                  let file = try? MP4File(source: source)
            else { return .failure(.unreadable) }
            let plan: MP4FilmPlan?
            do {
                plan = try MP4FilmEdit.plan(edited, file: file, source: source)
            } catch let refusal as MP4FilmEditRefusal {
                return .failure(.refused(refusal))
            } catch is SoundEditRefusal {
                // `MP4Edit` refuses a box whose size it cannot grow.
                return .failure(.refused(.unusualLayout))
            } catch {
                return .failure(.unreadable)
            }
            guard let plan, !plan.edit.isEmpty else { return .success(.unchanged) }
            let write = Write(file: file, plan: plan, path: resolved, named: path)
            return write.run(undoCopy: undoCopy, writer: writer)
        }
        return outcome ?? .failure(.heldByAnotherApp)
    }

    // MARK: - The write

    /// One save's write, read-back and undo step, once the plan is made.
    private struct Write {
        /// The film as read before the edit.
        let file: MP4File
        let plan: MP4FilmPlan
        /// The file the bytes go into, every symlink resolved, which the undo step names.
        let path: String
        /// The path the caller gave, which an error names.
        let named: String

        func run(undoCopy: ComparedFileSave.UndoCopy?, writer: @escaping FilePatchWrite.Writer) -> Result<
            Outcome,
            Failure
        > {
            let edit = plan.edit
            guard let before = FileStamp.current(ofFileAt: path) else { return .failure(.unreadable) }
            guard FileSpliceWrite.holdsOriginals(of: edit, fileAt: path) else { return .failure(
                .changedSinceRead
            ) }
            let kept = edit.hasStretch ? undoCopy.flatMap { keep(edit, in: $0) } : nil
            func discard() {
                for path in [kept?.incoming, kept?.outgoing].compactMap({ $0?.path }) {
                    undoCopy?.store.discard(path)
                }
            }
            do {
                try FileSpliceWrite.apply(edit, toFileAt: path, writer: writer)
            } catch {
                discard()
                return .failure(.failed(VFSError.fromErrno(error.code, path: .local(named))))
            }
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
                  FileSpliceWrite.holds(edit, source: source),
                  MP4FilmEdit.readsAsPlanned(source, plan: plan, original: file)
            else {
                try? FileSpliceWrite.apply(
                    edit.inverse,
                    toFileAt: path,
                    modified: before.modification
                )
                discard()
                return .failure(.notReadBack)
            }
            guard let after = FileStamp.current(ofFileAt: path) else {
                discard()
                return .success(.saved(undo: nil))
            }
            guard edit.hasStretch else {
                return .success(.saved(undo: .restorePatchedFile(
                    file: .local(path),
                    patches: edit.patches.inverse,
                    expected: after,
                    restored: before
                )))
            }
            guard let kept else { return .success(.saved(undo: nil)) }
            return .success(.saved(undo: .restoreFileStretch(
                file: .local(path),
                patches: edit.patches.inverse,
                stretch: kept,
                expected: after,
                restored: before
            )))
        }

        /// The stretch as undo writes it back, its two sides kept in the store: the old bytes incoming,
        /// the new outgoing. `nil` where either could not be kept, and then neither is.
        private func keep(_ edit: FileSpliceEdit, in copy: ComparedFileSave.UndoCopy) -> FileStretch? {
            let old = edit.old.isEmpty ? nil : copy.store.keep(edit.old, live: copy.live)
            if !edit.old.isEmpty, old == nil { return nil }
            // The first copy is live too, or the budget could make room for the second by taking it.
            let new = edit.new.isEmpty ? nil : copy.store.keep(
                edit.new,
                live: copy.live + [old].compactMap(\.self)
            )
            if !edit.new.isEmpty, new == nil {
                if let old { copy.store.discard(old) }
                return nil
            }
            return FileStretch(
                offset: edit.offset,
                incoming: old.map(VFSPath.local),
                outgoing: new.map(VFSPath.local)
            )
        }
    }
}
