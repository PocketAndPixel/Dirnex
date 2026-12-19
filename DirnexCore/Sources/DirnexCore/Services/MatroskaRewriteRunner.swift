import Foundation

/// A Matroska or WebM film to write again whole, because Get Info's edit of its metadata has no room in
/// its head and the user said yes (PLAN.md §M46 ▸ Slice 4).
///
/// A queued job rather than work inside Get Info, which is app-modal (Oleg, 2026-12-16): over a share a
/// film takes minutes to write again, and the queue gives it a bar, pause and Stop while the app stays
/// usable.
public struct MatroskaRewriteJob: Sendable, Equatable {
    /// The film, a path on this disk.
    public let path: String
    /// The metadata the film is to hold.
    public let edited: MatroskaMetadata
    /// The film as Get Info's Save left it. A film that has changed since is not written.
    public let witness: ArchiveUndoWitness?
    /// The modification date the same Save gave the film, to keep after the rewrite; `nil` lets the date
    /// move, as any write moves it.
    public let modified: Date?

    public init(
        path: String,
        edited: MatroskaMetadata,
        witness: ArchiveUndoWitness?,
        modified: Date? = nil
    ) {
        self.path = path
        self.edited = edited
        self.witness = witness
        self.modified = modified
    }
}

/// Runs a `.matroskaRewrite` job: `MatroskaMetadataSave.rewrite`, with the queue's progress and Stop.
///
/// Its answer, the undo step among it, rides home on ``OperationReport/matroskaRewrite``, where the window
/// journals it. A failure is there too, and not in ``OperationReport/failures``: the window says what
/// went wrong in a film's words, not a copy's.
public enum MatroskaRewriteRunner {
    /// - `undoCopy` says where the old film is kept for ⌘Z, asked just before the swap; `nil` from it
    ///   makes a rewrite that cannot be undone.
    public static func run(
        _ operation: FileOperation,
        undoCopy: @Sendable () -> ComparedFileSave.UndoCopy?,
        onProgress: @escaping @Sendable (OperationProgress) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> OperationReport {
        guard case let .matroskaRewrite(job) = operation.kind else { return .empty }
        let film = VFSPath.local(job.path)
        var completed: Int64 = 0
        let result = MatroskaMetadataSave.rewrite(
            job.edited,
            fileAt: job.path,
            expecting: job.witness,
            undoCopy: undoCopy,
            modified: job.modified
        ) { written, total in
            completed = Int64(written)
            onProgress(OperationProgress(
                totalBytes: Int64(total),
                completedBytes: Int64(written),
                totalItems: 1,
                completedItems: 0,
                currentItem: film
            ))
            return !isCancelled()
        }
        let landed = if case .success(.saved) = result { true } else { false }
        return OperationReport(
            completedItems: landed ? 1 : 0,
            completedBytes: completed,
            skipped: [],
            failures: [],
            wasCancelled: result == .failure(.cancelled),
            matroskaRewrite: result
        )
    }
}
