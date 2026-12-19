import Foundation

/// Saving an edit of a photo's metadata (PLAN.md §M46 ▸ Slices 5 and 11).
///
/// The core writes every format and ImageIO only reads (Oleg, 2026-12-16): ImageIO's own rewrite
/// dropped what it did not know from a JPEG, and in a HEIC left a date or a place where it did not read
/// back. Inside one coordinated write (`CoordinatedFileWrite`), the file's size and modification time are
/// checked against what was read, the new bytes are made from the file as it is, its old bytes go to the
/// undo store, and the new ones are written over them in the same file (`InPlaceFileWrite`), so its inode,
/// Finder tags, extended attributes, ACL and hard links stay. Then it is read back twice: by the core,
/// which finds every segment, box, chunk and directory the edit did not touch as it was, and by ImageIO, through
/// `reader`, which has to read the edit as asked and everything else as before. A file that reads any
/// other way is given its old bytes back.
///
/// The modification date moves, as with any write (Oleg, 2026-12-16), so Synchronize sees the edit.
public enum PhotoMetadataSave {
    public enum Failure: Error, Equatable {
        /// The file's size or modification time is not what was read. Nothing was written.
        case changedSinceRead
        /// The file could not be read.
        case unreadable
        /// The edit cannot be written, for this reason. Nothing was written.
        case refused(PhotoEditRefusal)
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

    /// ImageIO's reading of the file at a path, which the app supplies since the core does not import it.
    public typealias Reader = (_ path: String) -> PhotoDetails?

    /// Whether the file at `path` is one Get Info edits: a JPEG, or a HEIC. Reads its first bytes.
    public static func canEdit(fileAt path: String) -> Bool {
        // A PNG or a TIFF once the app asks about a TIFF's later pages (PLAN.md §M46 ▸ Slice 11).
        [.jpeg, .heif].contains(editableFormat(fileAt: path))
    }

    /// Which of the formats this saves the file at `path` is, or `nil` for any other. Reads its first
    /// bytes, and a TIFF's directories: a camera's RAW is a TIFF in shape, and stays read-only. So does one
    /// not named as a TIFF, since a RAW this does not know would be.
    public static func editableFormat(fileAt path: String) -> PhotoFormat? {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
              let head = try? source.read(at: 0, count: 64), let format = PhotoMetadataWrite.format(
                  of: head
              )
        else { return nil }
        guard format == .tiff else { return format }
        guard ["tif", "tiff"].contains((path as NSString).pathExtension.lowercased()) else { return nil }
        let directories = try? TIFFDirectories { offset, count in
            ((try? source.read(at: UInt64(offset), count: count)) ?? Data()).map(\.self)
        }
        return directories?.isRAW == false ? .tiff : nil
    }

    /// Saves `edited` into the file at `path`. `witness` is the file as it was read, `nil` to skip that
    /// check. `undoCopy` says where the old bytes are kept for ⌘Z, `nil` for a save that cannot be undone.
    /// Blocking; call it off the main thread.
    public static func save(
        _ edited: PhotoMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?,
        reader: Reader
    ) -> Result<Outcome, Failure> {
        save(
            edited,
            toFileAt: path,
            expecting: witness,
            undoCopy: undoCopy,
            reader: reader,
            writer: InPlaceFileWrite.writeAll
        )
    }

    /// `save`, with the writer a test can make fail partway.
    static func save( // swiftlint:disable:this function_parameter_count
        _ edited: PhotoMetadata,
        toFileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: ComparedFileSave.UndoCopy?,
        reader: Reader,
        writer: InPlaceFileWrite.Writer
    ) -> Result<Outcome, Failure> {
        // The undo step has to name the file the bytes went into, not a symlink to it.
        guard let resolved = ComparedFileSave.resolvedPath(path) else { return .failure(.unreadable) }
        let outcome = CoordinatedFileWrite.run(resolved) { resolved -> Result<Outcome, Failure> in
            if let witness, !witness.matchesFile(at: resolved) { return .failure(.changedSinceRead) }
            guard let previous = FileManager.default.contents(atPath: resolved).map([UInt8].init),
                  let original = reader(resolved)
            else { return .failure(.unreadable) }
            let made: PhotoMetadataWrite.Rewritten?
            do throws(PhotoEditRefusal) {
                made = try PhotoMetadataWrite.rewrite(previous, edited: edited, original: original)
            } catch {
                return .failure(.refused(error))
            }
            guard let rewritten = made else { return .success(.unchanged) }
            let write = Write(
                rewritten: rewritten, previous: previous, path: resolved, named: path,
                edited: edited,
                original: original, undoCopy: undoCopy
            )
            return write.run(reader: reader, writer: writer)
        }
        return outcome ?? .failure(.heldByAnotherApp)
    }

    /// One save's write, read-back and undo step, once the new bytes are made.
    private struct Write {
        let rewritten: PhotoMetadataWrite.Rewritten
        let previous: [UInt8]
        /// The file the bytes go into, every symlink resolved, which the undo step names.
        let path: String
        /// The path the caller gave, which an error names.
        let named: String
        let edited: PhotoMetadata
        let original: PhotoDetails
        let undoCopy: ComparedFileSave.UndoCopy?

        func run(reader: Reader, writer: InPlaceFileWrite.Writer) -> Result<Outcome, Failure> {
            let previousTime = InPlaceFileWrite.modificationTime(ofFileAt: path)
            let snapshot = undoCopy?.store.capture(archiveAt: path, live: undoCopy?.live ?? [])
            func discard() {
                if let snapshot { undoCopy?.store.discard(snapshot.snapshot) }
            }
            func putBack() {
                try? InPlaceFileWrite.replaceContents(
                    ofFileAt: path,
                    with: Data(previous),
                    modified: previousTime
                )
                discard()
            }
            do {
                try InPlaceFileWrite.replaceContents(
                    ofFileAt: path,
                    with: Data(rewritten.bytes),
                    writer: writer
                )
            } catch {
                if error.touchedTheFile { putBack() } else { discard() }
                return .failure(.failed(VFSError.fromErrno(error.code, path: .local(named))))
            }
            guard let written = FileManager.default.contents(atPath: path).map([UInt8].init),
                  PhotoMetadataWrite.holdsOnlyTheEdit(
                      written,
                      original: previous,
                      rewritten: rewritten
                  ),
                  let details = reader(path),
                  PhotoMetadataWrite.readsAsEdited(details, edited: edited, original: original)
            else {
                putBack()
                return .failure(.notReadBack)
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
    }
}
