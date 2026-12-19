import Foundation

/// Runs a `.metadataBatch` job: ``MetadataBatch/run(_:files:photoReader:undoCopy:onProgress:isCancelled:)``
/// over the job's sources, with the queue's progress, pause and Stop (PLAN.md §M46 ▸ Slice 8).
///
/// Its answer rides home on ``OperationReport/metadataBatch``, where the window journals the one record
/// and words what failed in a photo's or a song's terms rather than a copy's.
public enum MetadataBatchRunner {
    /// - `photoReader` is ImageIO's reading of a photo, `nil` to leave photos alone.
    /// - `undoCopy` gives the undo store and its live copies, asked before each file.
    public static func run(
        _ operation: FileOperation,
        photoReader: MetadataBatch.PhotoReader?,
        undoCopy: @escaping @Sendable () -> ComparedFileSave.UndoCopy?,
        onProgress: @escaping @Sendable (OperationProgress) -> Void = { _ in },
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> OperationReport {
        guard case let .metadataBatch(job) = operation.kind else { return .empty }
        var completedBytes: Int64 = 0
        let outcome = MetadataBatch.run(
            job,
            files: operation.sources,
            photoReader: photoReader,
            undoCopy: undoCopy,
            onProgress: { progress in
                completedBytes = progress.completedBytes
                onProgress(progress)
            },
            isCancelled: isCancelled
        )
        return OperationReport(
            completedItems: outcome.changed.count,
            completedBytes: completedBytes,
            skipped: [],
            failures: [],
            wasCancelled: outcome.wasCancelled,
            metadataBatch: outcome
        )
    }
}
