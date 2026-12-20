import Foundation

/// A change to several photos and songs at once, as Get Info's multi-selection sheet saves it (PLAN.md
/// §M46 ▸ Slice 8). A description, `Equatable` as every queued job is; ``MetadataBatch`` runs it.
public struct MetadataBatchJob: Sendable, Equatable {
    /// What changes in each photo, `nil` to leave photos alone.
    public let photo: PhotoBatchEdit?
    /// What changes in each song, `nil` to leave songs alone.
    public let sound: SoundBatchEdit?
    /// Whether the old bytes are kept so one ⌘Z puts every file back. `false` once the user agreed to a
    /// batch Undo cannot put back (``canUndo(fileCount:totalBytes:budget:)``): the batch then journals
    /// nothing at all, not the part that happened to fit.
    public let keepsUndo: Bool
    /// The modification date the same Save gave the files, which each keeps after its write; `nil` lets
    /// the date move, as any write moves it. The Save's attributes are written before the job runs, so
    /// without it the job's writes would undo the date the user set (Oleg, 2026-12-16: the metadata's
    /// write first, then a Modified date the panel set over it).
    public let modified: Date?

    public init(
        photo: PhotoBatchEdit? = nil,
        sound: SoundBatchEdit? = nil,
        keepsUndo: Bool,
        modified: Date? = nil
    ) {
        self.photo = photo
        self.sound = sound
        self.keepsUndo = keepsUndo
        self.modified = modified
    }

    /// The most files one batch journals. Each file is a step in a record that is encoded again with every
    /// later change (docs/NOTES.md ▸ Design lessons, journaling limits a bulk operation's size): a photo's
    /// is about 450 bytes, so 2 000 of them and the songs' patches (``MetadataBatch/journalBudget``) come to
    /// about 1.6 MB, under the 2.3 MB that note measured at 60 ms a change.
    public static let undoFileLimit = 2000

    /// Whether a batch of `fileCount` files, `totalBytes` together, can be undone.
    ///
    /// Every photo keeps its whole old file in the undo store, and so does a song whose tags have no room
    /// beside them, so the batch is undoable only where all of them fit in the store at once. Otherwise
    /// one file's copy would push out another's, and ⌘Z would put back some of the files and not the
    /// rest. Asked of the sizes alone, as an archive's rewrite is (``ArchiveUndoBudget/admits(archiveOfSize:)``):
    /// the store's other copies give way to a newer one.
    public static func canUndo(
        fileCount: Int,
        totalBytes: Int64,
        budget: ArchiveUndoBudget = .default
    ) -> Bool {
        fileCount <= undoFileLimit && budget.admits(archiveOfSize: totalBytes)
    }
}

/// What a ``MetadataBatchJob`` did, file by file.
public struct MetadataBatchOutcome: Sendable, Equatable {
    /// Why one file was not changed. Nothing was written to it.
    public enum Reason: Sendable, Equatable {
        case photo(PhotoMetadataSave.Failure)
        case sound(SoundMetadataSave.Failure)
        /// The shift takes the photo's date taken out of the years 1 to 9999.
        case dateOutOfRange
    }

    public struct Failure: Sendable, Equatable {
        public let path: VFSPath
        public let reason: Reason

        public init(path: VFSPath, reason: Reason) {
            self.path = path
            self.reason = reason
        }
    }

    /// The files the batch wrote, in order.
    public var changed: [VFSPath] = []
    /// The files that already held the edit, which were not written.
    public var unchanged: [VFSPath] = []
    /// The photos whose date the edit would have moved, which have none. They may still be among
    /// ``changed`` for their place.
    public var undated: [VFSPath] = []
    /// The files that are neither a photo nor a song this batch changes, which were not read.
    public var skipped: [VFSPath] = []
    public var failures: [Failure] = []
    /// Files written with no copy kept for ⌘Z although the batch keeps one: the store could not write it.
    /// The record puts back the rest.
    public var withoutUndo: [VFSPath] = []
    /// The steps that put every changed file back, in the order they were written; empty for a batch that
    /// keeps no undo.
    public var undo: [UndoStep] = []
    /// Whether Stop ended the batch before its last file. What was written stays, with its undo.
    public var wasCancelled = false

    public init() {}
}

/// Runs a ``MetadataBatchJob`` over its files, one at a time, each through the save Get Info uses for one
/// file (``PhotoMetadataSave``, ``SoundMetadataSave``): its own read, its witness, its read-back, and its
/// old bytes put back on any failure. A failure leaves that file as it was and the batch goes on.
///
/// **The batch keeps its own copies.** The undo store drops any copy the journal does not name
/// (``ArchiveUndoBudget/plan(adding:held:live:)``), and the batch's record is journaled only when it ends,
/// so each file's save is told the copies the earlier files made are live, after the journal's own: the
/// store gives way from the oldest record first, and ``MetadataBatchJob/canUndo(fileCount:totalBytes:budget:)``
/// has already said the batch fits.
///
/// **A song's patches are journaled up to a budget for the whole batch** (``journalBudget``), not each
/// song's 256 KiB. Past it a song keeps its old file in the store, which the same rule has room for.
public enum MetadataBatch {
    /// ImageIO's reading of the photo at a path, which the app supplies since the core does not import it.
    public typealias PhotoReader = @Sendable (_ path: String) -> PhotoDetails?

    /// The most a batch's songs journal as patches, together. Patches encode at about 2.7 times their
    /// bytes, so this is about 700 KB of the record. A song's step is about a kilobyte encoded, and up to
    /// 160 KB where its picture moves (measured 2026-12-17, PLAN.md §M46 ▸ Slice 8): some 500 songs
    /// journal their edits, and past that, or past a few whose pictures moved, a song keeps its old file
    /// in the store.
    public static let journalBudget = 256 * 1024

    /// Runs `job` over `files`. Blocking; call it off the main thread.
    ///
    /// - `photoReader` reads a photo for its save, `nil` to leave photos alone.
    /// - `undoCopy` gives the undo store and its live copies, asked before each file so the journal's are
    ///   current; `nil` from it, or a job that keeps no undo, writes without copies.
    /// - `isCancelled` is asked before each file, and the queue's pause blocks in it.
    public static func run(
        _ job: MetadataBatchJob,
        files: [FileEntry],
        photoReader: PhotoReader?,
        undoCopy: @escaping @Sendable () -> ComparedFileSave.UndoCopy?,
        onProgress: (OperationProgress) -> Void = { _ in },
        isCancelled: () -> Bool = { false }
    ) -> MetadataBatchOutcome {
        run(
            job,
            files: files,
            photoReader: photoReader,
            undoCopy: undoCopy,
            journalBudget: journalBudget,
            onProgress: onProgress,
            isCancelled: isCancelled
        )
    }

    /// `run`, with the journal budget a test can make small.
    static func run( // swiftlint:disable:this function_parameter_count
        _ job: MetadataBatchJob,
        files: [FileEntry],
        photoReader: PhotoReader?,
        undoCopy: @escaping @Sendable () -> ComparedFileSave.UndoCopy?,
        journalBudget: Int,
        onProgress: (OperationProgress) -> Void,
        isCancelled: () -> Bool
    ) -> MetadataBatchOutcome {
        var run = Run(
            job: job,
            photoReader: photoReader,
            undoCopy: undoCopy,
            journalBudget: journalBudget
        )
        let totalBytes = files.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
        var doneBytes: Int64 = 0
        for (index, file) in files.enumerated() {
            onProgress(OperationProgress(
                totalBytes: totalBytes,
                completedBytes: doneBytes,
                totalItems: files.count,
                completedItems: index,
                currentItem: file.path
            ))
            if isCancelled() {
                run.outcome.wasCancelled = true
                break
            }
            run.change(file)
            doneBytes += max(0, file.byteSize)
        }
        if !run.outcome.wasCancelled {
            onProgress(OperationProgress(
                totalBytes: totalBytes,
                completedBytes: doneBytes,
                totalItems: files.count,
                completedItems: files.count,
                currentItem: nil
            ))
        }
        return run.outcome
    }

    /// `step` expecting the file as it is now, after the batch gave it the Save's modification date, so
    /// ⌘Z finds the file it expects. A step of another kind is returned as it is; a save here makes none.
    static func restamped(_ step: UndoStep) -> UndoStep {
        switch step {
        case let .restoreSavedFile(file, snapshot, _, restored):
            guard let now = ArchiveUndoWitness.current(ofFileAt: file.path) else { return step }
            return .restoreSavedFile(
                file: file,
                snapshot: snapshot,
                expected: now,
                restored: restored
            )
        case let .restorePatchedFile(file, patches, _, restored):
            guard let now = FileStamp.current(ofFileAt: file.path) else { return step }
            return .restorePatchedFile(
                file: file,
                patches: patches,
                expected: now,
                restored: restored
            )
        default:
            return step
        }
    }

    /// One batch's state as it goes.
    private struct Run {
        let job: MetadataBatchJob
        let photoReader: PhotoReader?
        let undoCopy: @Sendable () -> ComparedFileSave.UndoCopy?
        var outcome = MetadataBatchOutcome()
        /// The copies this batch has kept so far, which the store must not drop for the next file.
        var kept: [String] = []
        /// The most the songs journal as patches, together.
        let journalBudget: Int
        /// What the songs have journaled as patches so far.
        var journaled = 0

        init(
            job: MetadataBatchJob,
            photoReader: PhotoReader?,
            undoCopy: @escaping @Sendable () -> ComparedFileSave.UndoCopy?,
            journalBudget: Int
        ) {
            self.job = job
            self.photoReader = photoReader
            self.undoCopy = undoCopy
            self.journalBudget = journalBudget
        }

        mutating func change(_ file: FileEntry) {
            guard file.kind == .file, file.path.backend == .local else {
                outcome.skipped.append(file.path)
                return
            }
            let path = file.path.path
            if let edit = job.photo, !edit.isEmpty, let reader = photoReader,
               PhotoMetadataSave.canEdit(fileAt: path) {
                changePhoto(file.path, edit: edit, reader: reader)
            } else if let edit = job.sound, !edit.isEmpty, SoundMetadataSave.canEdit(fileAt: path) {
                changeSong(file.path, edit: edit)
            } else {
                outcome.skipped.append(file.path)
            }
        }

        private mutating func changePhoto(_ file: VFSPath, edit: PhotoBatchEdit, reader: PhotoReader) {
            let witness = ArchiveUndoWitness.current(ofFileAt: file.path)
            guard let details = reader(file.path) else {
                outcome.failures.append(.init(path: file, reason: .photo(.unreadable)))
                return
            }
            let original = PhotoMetadata(details)
            if edit.changesDate, original.dateTaken == nil { outcome.undated.append(file) }
            guard let edited = edit.applied(to: original) else {
                outcome.failures.append(.init(path: file, reason: .dateOutOfRange))
                return
            }
            guard !PhotoMetadata.Changes(from: original, to: edited).isEmpty else {
                outcome.unchanged.append(file)
                return
            }
            let result = PhotoMetadataSave.save(
                edited,
                toFileAt: file.path,
                expecting: witness,
                undoCopy: copy(),
                reader: reader
            )
            switch result {
            case .success(.unchanged): outcome.unchanged.append(file)
            case let .success(.saved(undo)): record(file, undo: undo)
            case let .failure(failure): outcome.failures.append(
                    .init(path: file, reason: .photo(failure))
                )
            }
        }

        private mutating func changeSong(_ file: VFSPath, edit: SoundBatchEdit) {
            let witness = ArchiveUndoWitness.current(ofFileAt: file.path)
            guard let source = try? FileByteSource(url: URL(fileURLWithPath: file.path)),
                  let details = try? MediaDetails(source: source)
            else {
                outcome.failures.append(.init(path: file, reason: .sound(.unreadable)))
                return
            }
            let original = SoundMetadata(details.tags)
            let edited = edit.applied(to: original)
            guard edited.normalized != original.normalized || edit.cover != nil else {
                outcome.unchanged.append(file)
                return
            }
            let result = SoundMetadataSave.save(
                edited,
                cover: edit.cover,
                toFileAt: file.path,
                expecting: witness,
                undoCopy: copy(),
                journalLimit: job.keepsUndo ? max(0, journalBudget - journaled) : 0
            )
            switch result {
            case .success(.unchanged): outcome.unchanged.append(file)
            case let .success(.saved(undo)): record(file, undo: undo)
            case let .failure(failure): outcome.failures.append(
                    .init(path: file, reason: .sound(failure))
                )
            }
        }

        /// The store for the next file's old bytes, with this batch's own copies live after the journal's.
        private func copy() -> ComparedFileSave.UndoCopy? {
            guard job.keepsUndo, let copy = undoCopy() else { return nil }
            return ComparedFileSave.UndoCopy(store: copy.store, live: copy.live + kept)
        }

        private mutating func record(_ file: VFSPath, undo: UndoStep?) {
            outcome.changed.append(file)
            var undo = undo
            if let modified = job.modified {
                FileModificationDate.set(modified, ofFileAt: file.path)
                undo = undo.map(MetadataBatch.restamped)
            }
            guard job.keepsUndo else { return }
            guard let undo else {
                outcome.withoutUndo.append(file)
                return
            }
            outcome.undo.append(undo)
            kept.append(
                contentsOf: UndoRecord(label: .changeAttributes, steps: [undo]).archiveSnapshotPaths
            )
            if case let .restorePatchedFile(_, patches, _, _) = undo { journaled += patches.byteCount }
        }
    }
}
