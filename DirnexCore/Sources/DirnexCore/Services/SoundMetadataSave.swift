import Foundation

/// Saving an edit of a song's tags (PLAN.md §M46 ▸ Slice 6): a FLAC file's comments, an MP3's ID3 tags, an
/// M4A's items.
///
/// Inside one coordinated write (`CoordinatedFileWrite`), the file's size and modification time are
/// checked against what was read, the edit is planned from the file as it is, and written into the same
/// file, so its inode, Finder tags, extended attributes, ACL and hard links stay
/// (`SoundFileWrite`):
///
/// - **as patches** where every stretch keeps its length, the tag taking the edit from the room beside it;
/// - **from the first stretch on** where one does not, the bytes after it moved: a song is megabytes, and
///   the plan writes the whole file only where its form left no room (PLAN.md §M46 ▸ Proposed).
///
/// Then it is read back: the bytes the plan wrote have to be where it put them, the bytes it moved
/// unchanged, and the core's reader has to find the tags as edited with everything else as it was,
/// pictures byte for byte. A file that reads any other way is given its old bytes back.
///
/// **Undo.** Patches up to 256 KiB, which almost every edit is, are journaled with their inverse, as a
/// film's are (`UndoStep.restorePatchedFile`). Anything larger keeps the old file in the undo store
/// (`UndoStep.restoreSavedFile`), as a photo does.
///
/// The modification date moves, as with any write (Oleg, 2026-12-16), so Synchronize sees the edit.
public enum SoundMetadataSave {
    public enum Failure: Error, Equatable {
        /// The file's size or modification time is not what was read. Nothing was written.
        case changedSinceRead
        /// The file could not be read as a song.
        case unreadable
        /// The edit cannot be written, for this reason. Nothing was written.
        case refused(SoundEditRefusal)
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

    /// Whether the file at `path` is a song this saves into: FLAC, MPEG audio, or MP4. Reads its head.
    public static func canEdit(fileAt path: String) -> Bool {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)) else { return false }
        return (try? Song(source: source)) != nil
    }

    /// The other tags of the song at `path` as Get Info's table edits them (PLAN.md §M46 ▸ Slice 14), or
    /// `nil` where the file is no song this saves into or keeps them in a form it does not write.
    public static func otherTags(fileAt path: String) -> SoundOtherTags? {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
              let song = try? Song(source: source)
        else { return nil }
        return song.otherTags(source: source)
    }

    /// Saves `edited`, `cover` where given (PLAN.md §M46 ▸ Slice 10) and the other tags `other` where given
    /// (Slice 14), into the file at `path`.
    /// `witness` is the file as it was read, `nil` to skip that check. `undoCopy` says where the old bytes
    /// are kept when the edit is too large to journal, `nil` for a save whose large edit cannot be undone.
    /// `journalLimit` is the most the edit may journal as patches, ``journalLimit`` where `nil`; a batch
    /// gives less, so its one record stays small (PLAN.md §M46 ▸ Slice 8). Blocking; call it off the main
    /// thread.
    public static func save(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?,
        journalLimit: Int? = nil
    ) -> Result<Outcome, Failure> {
        save(
            edited,
            cover: cover,
            other: other,
            toFileAt: path,
            expecting: witness,
            undoCopy: undoCopy,
            journalLimit: journalLimit,
            writer: FilePatchWrite.writeAll
        )
    }

    /// `save`, with the writer a test can make fail partway.
    static func save(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?,
        journalLimit: Int? = nil,
        writer: @escaping FilePatchWrite.Writer
    ) -> Result<Outcome, Failure> {
        // The undo step has to name the file the bytes went into, not a symlink to it.
        guard let resolved = ComparedFileSave.resolvedPath(path) else { return .failure(.unreadable) }
        let outcome = CoordinatedFileWrite.run(resolved) { resolved -> Result<Outcome, Failure> in
            if let witness, !witness.matchesFile(at: resolved) { return .failure(.changedSinceRead) }
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: resolved)),
                  let song = try? Song(source: source)
            else { return .failure(.unreadable) }
            let planned: (plan: SoundTagPlan, chunkOffsets: [UInt64]?)?
            do {
                planned = try song.plan(edited, cover: cover, other: other, source: source)
            } catch let refusal as SoundEditRefusal {
                return .failure(.refused(refusal))
            } catch {
                return .failure(.unreadable)
            }
            guard let planned, !planned.plan.edit.isEmpty else { return .success(.unchanged) }
            let edit = planned.plan.edit
            if !edit.keepsLength, max(edit.fileLength, edit.newLength) - edit.tailStart > SoundFileEdit.tailLimit {
                return .failure(.refused(.tooLargeToWriteWhole))
            }
            guard let pictures = try? song.tags.pictures.map({ try $0.data(from: source) }) else {
                return .failure(.unreadable)
            }
            let write = Write(
                song: song,
                plan: planned.plan,
                chunkOffsets: planned.chunkOffsets,
                pictures: pictures,
                path: resolved,
                named: path,
                journalLimit: journalLimit ?? Self.journalLimit
            )
            return write.run(undoCopy: undoCopy, writer: writer)
        }
        return outcome ?? .failure(.heldByAnotherApp)
    }

    // MARK: - The write

    /// The most an edit journals as patches; past it the old file goes to the undo store, as a film's
    /// head edit does (`MatroskaEditPlan.inPlaceLimit`).
    static let journalLimit = MatroskaEditPlan.inPlaceLimit

    /// One save's write, read-back and undo step, once the plan is made.
    private struct Write {
        let song: Song
        let plan: SoundTagPlan
        let chunkOffsets: [UInt64]?
        /// The pictures' bytes before the write.
        let pictures: [Data]
        /// The file the bytes go into, every symlink resolved, which the undo step names.
        let path: String
        /// The path the caller gave, which an error names.
        let named: String
        /// The most the edit journals as patches; past it the old file goes to the undo store.
        let journalLimit: Int

        func run(undoCopy: ComparedFileSave.UndoCopy?, writer: @escaping FilePatchWrite.Writer) -> Result<
            Outcome,
            Failure
        > {
            let edit = plan.edit
            let patches = edit.keepsLength ? edit.patches : []
            let journals = edit.keepsLength && patches.byteCount <= journalLimit
            guard let before = FileStamp.current(ofFileAt: path) else { return .failure(.unreadable) }
            if edit.keepsLength, !FilePatchWrite.holdsOriginals(of: patches, fileAt: path) {
                return .failure(.changedSinceRead)
            }
            let oldTail = edit.keepsLength ? nil : SoundFileWrite.readTail(of: edit, fileAt: path)
            if !edit.keepsLength, oldTail == nil { return .failure(.unreadable) }
            let snapshot = journals ? nil : undoCopy?.store.capture(
                archiveAt: path,
                live: undoCopy?.live ?? []
            )
            func discard() {
                if let snapshot { undoCopy?.store.discard(snapshot.snapshot) }
            }
            func putBack() {
                if let oldTail {
                    SoundFileWrite.restoreTail(
                        edit,
                        old: oldTail,
                        toFileAt: path,
                        modified: before.modification
                    )
                } else {
                    try? FilePatchWrite.apply(
                        patches.inverse,
                        toFileAt: path,
                        modified: before.modification
                    )
                }
                discard()
            }
            do {
                if let oldTail {
                    try SoundFileWrite.writeTail(edit, old: oldTail, toFileAt: path, writer: writer)
                } else {
                    try FilePatchWrite.apply(patches, toFileAt: path, writer: writer)
                }
            } catch {
                discard()
                return .failure(.failed(VFSError.fromErrno(error.code, path: .local(named))))
            }
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
                  SoundFileWrite.holds(edit, source: source),
                  oldTail.map({ SoundFileWrite.movedIntact(edit, old: $0, new: source) }) ?? true,
                  song.readsAsPlanned(plan, chunkOffsets: chunkOffsets, source: source),
                  picturesIntact(source)
            else {
                putBack()
                return .failure(.notReadBack)
            }
            if journals, let after = FileStamp.current(ofFileAt: path) {
                return .success(.saved(undo: .restorePatchedFile(
                    file: .local(path),
                    patches: patches.inverse,
                    expected: after,
                    restored: before
                )))
            }
            guard let snapshot, let current = ArchiveUndoWitness.current(ofFileAt: path) else {
                discard()
                return .success(.saved(undo: nil))
            }
            return .success(.saved(undo: .restoreSavedFile(
                file: .local(path),
                snapshot: .local(snapshot.snapshot),
                expected: current,
                restored: snapshot.restored
            )))
        }

        /// Whether the pictures the file now holds are the ones the plan names, byte for byte: each kept
        /// one as it was, and a new cover as given.
        private func picturesIntact(_ source: any RandomAccessByteSource) -> Bool {
            guard let song = try? Song(source: source),
                  let now = try? song.tags.pictures.map({ try $0.data(from: source) })
            else { return false }
            return now == SoundPictureSlot.bytes(plan.pictures, old: pictures)
        }
    }
}
