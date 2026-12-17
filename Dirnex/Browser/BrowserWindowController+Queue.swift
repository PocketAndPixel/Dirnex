import AppKit
import DirnexCore

/// The window's bridge to the shared `FileOperationQueue` (PLAN.md §M2): it enqueues the
/// panes' copy/move operations, drives the queue bar from the live snapshot stream, and
/// re-lists both panes as jobs finish. All byte work and scheduling live in the tested
/// `DirnexCore` queue; this is the AppKit shell over it.
extension BrowserWindowController {
    // MARK: - PanelHost

    func enqueue(
        _ operation: FileOperation,
        id: OperationJobID,
        conflictPolicy: ConflictPolicy,
        resolveConflict: (@Sendable (ConflictContext) -> ConflictResolution)?,
        onError: (@Sendable (OperationErrorContext) -> ErrorResolution)?
    ) {
        let queue = queue
        Task {
            await queue.enqueue(
                operation,
                id: id,
                conflictPolicy: conflictPolicy,
                resolveConflict: resolveConflict,
                onError: onError
            )
        }
    }

    func runToCompletion(
        _ operations: [FileOperation],
        conflictPolicy: ConflictPolicy,
        onError: (@Sendable (OperationErrorContext) -> ErrorResolution)?
    ) async {
        let queue = queue
        for operation in operations {
            await queue.enqueue(operation, conflictPolicy: conflictPolicy, onError: onError)
        }
        await queue.waitUntilIdle()
    }

    // MARK: - Observation

    /// Drain the queue's snapshot stream into the UI for the window's lifetime. The task is
    /// canceled in `deinit`; `[weak self]` with a per-iteration re-bind keeps the window
    /// from being pinned alive by the loop while it waits for the next snapshot.
    func startObservingQueue() {
        queueObservation = Task { [weak self] in
            guard let queue = self?.queue else { return }
            let stream = await queue.observe()
            for await snapshot in stream {
                guard let self else { break }
                handle(snapshot)
            }
        }
    }

    private func handle(_ snapshot: QueueSnapshot) {
        lastPaused = snapshot.isPaused
        // React to any job that just reached a terminal state before deciding visibility, so
        // the final completion still refreshes the panes even as the bar collapses.
        finalizeCompletedJobs(in: snapshot)

        // Visibility first, then the render — because an idle snapshot *resets* the bar, and the
        // reset has to happen while it is off screen. Every snapshot goes through `update`,
        // idle included, so there is one call site and nothing to remember to do on the way out.
        setQueueBar(visible: !snapshot.isIdle)
        queueBar.update(with: snapshot)
        // Before `clearFinished` below, which is what makes the dialog's terminal snapshot certain:
        // the jobs it follows are dropped only after this has shown it their end (PLAN.md §M41).
        transferDialog?.handle(snapshot)

        // Batch drained: forget it so the next batch's bar starts from zero rather than
        // inheriting the finished jobs' bytes.
        if snapshot.isIdle, !snapshot.jobs.isEmpty {
            finalizedJobs.removeAll()
            let queue = queue
            Task { await queue.clearFinished() }
        }
    }

    /// For each newly-finished (or canceled) job, re-list both panes so the source (for a
    /// move) and destination reflect the change at once, and surface any failures. The
    /// FSEvents watchers would catch up on their own, but an explicit refresh is immediate.
    private func finalizeCompletedJobs(in snapshot: QueueSnapshot) {
        for job in snapshot.jobs where job.status == .finished || job.status == .cancelled {
            guard finalizedJobs.insert(job.id).inserted else { continue }
            // Two kinds hand their report back to the gesture that queued them and take nothing
            // from the tail below — see `reportsToItsGesture(_:)` for why, and for the reason that
            // question is a function rather than two `if case`s.
            if Self.reportsToItsGesture(job.kind) {
                deliverJobReport(job.report ?? .empty, kind: job.kind, id: job.id)
                continue
            }
            // A search snapshot re-lists nothing, so the refresh below cannot take a moved hit out
            // of it. The report says which items really moved — a stopped or skipped one is still
            // there and keeps its row — and the job knows no tab, so both panes check all of theirs.
            if let report = job.report {
                let changes = SearchSnapshot.changes(made: report, by: job.kind)
                leftPanel.applySearchHitChanges(changes, canReturn: true)
                rightPanel.applySearchHitChanges(changes, canReturn: true)
            }
            refreshPanes()
            guard let report = job.report else { continue }
            // Journal whatever landed, a stopped job's finished items and the one it stopped partway
            // through included, so Cmd+Z can reverse it; `transfer` returns nil when nothing is
            // reversible.
            if let record = UndoRecord.transfer(kind: job.kind, report: report) {
                undoController.record(record)
            }
            // A checksum job's answer arrives here rather than through a completion closure, so it
            // reaches the user by the one path a finished job already travels — even if the pane
            // that started it has since changed tabs.
            presentChecksumOutcome(of: report, kind: job.kind)
            // A recursive attributes apply owns both halves of its finish: it journals its own undo
            // record (there are no `outcomes` for `transfer` to work from) and reports its own
            // per-item failures, which are ordinary collected refusals rather than the whole-job
            // failure `reportFailures` describes.
            if case .attributes = job.kind {
                presentAttributeApplyOutcome(of: report, kind: job.kind)
                continue
            }
            // A film rewrite journals its own step and words its own failure, in a film's terms.
            if case .matroskaRewrite = job.kind {
                presentMatroskaRewriteOutcome(of: report, kind: job.kind)
                continue
            }
            // So does a change to several photos and songs, in their terms.
            if case .metadataBatch = job.kind {
                presentMetadataBatchOutcome(of: report)
                continue
            }
            // A pack reports its archive, or the writer's own refusal, through `presentPackOutcome`,
            // and a `VFSError` about a path the ordinary way below: the tool missing, the write or
            // the upload refused, a source gone, a file where a typed folder would go.
            //
            // **Both kinds go on to the tail now.** The encrypted one used to `continue` here, on the
            // grounds that everything it could get wrong was an `EncryptedArchiveError`. That stopped
            // being true when M24 Slice 6 sent its refused uploads and failed walks home as
            // `failures` with no outcome, which `presentPackOutcome` reads as a cancel — so they said
            // nothing, and the sources staged for it were never swept. Found 2026-11-18 adding typed
            // folders, whose refusal would have been silent too (docs/NOTES.md ▸ Guards).
            if Self.isPack(job.kind) {
                presentPackOutcome(of: report, into: job.destinationDirectory)
            }
            sweepStagedTrees(of: job.kind)
            // What the copy could not carry besides bytes (PLAN.md §M25 Slice 5b). Said on the
            // status line and never in a dialog, and said whether or not the job also failed: the
            // two are different facts — a job can move every byte of every file and still have
            // dropped their modification times, which is what a same-account SFTP duplicate does by
            // construction.
            if let loss = report.metadataLoss {
                presentMetadataLoss(loss, of: report)
            }
            if !report.failures.isEmpty {
                reportFailures(report, kind: job.kind)
            }
        }
    }

    /// Whether a finished job reports through the **gesture that queued it** rather than through
    /// the pane refresh and copy/move wording every other kind takes.
    ///
    /// Two kinds do, for the same reason worded twice. A **materialize** changes nothing either
    /// pane is showing — its destination is a temp root, so re-listing would spend a request per
    /// remote pane to redraw rows that cannot have moved — and a **save-back** re-baselines exactly
    /// what landed and refreshes only the directories it wrote into, which a blanket refresh cannot
    /// know. Both would also be *worded* wrongly by the tail: a refused upload of forty files is
    /// not "Couldn't move 40 items".
    ///
    /// A function with an exhaustive `switch` rather than two `if case`s in the loop, and that is
    /// the point: this is the seam whose **absence** nothing else can see. A kind that never
    /// reaches its deliverer leaves the gesture waiting on a report that will not come — for a
    /// save-back, a batch that never finishes and, because the gather is serialized, no further
    /// save-back for the life of the window. Naming the rule makes it assertable with no window,
    /// and makes the next kind added a compile error here.
    static func reportsToItsGesture(_ kind: FileOperation.Kind) -> Bool {
        switch kind {
        case .materialize, .writeBack: true
        case .copy, .move, .checksum, .attributes, .pack, .plainPack, .matroskaRewrite, .metadataBatch:
            false
        }
    }

    /// Hand a finished job's report to whichever gesture is waiting for it.
    private func deliverJobReport(
        _ report: OperationReport,
        kind: FileOperation.Kind,
        id: OperationJobID
    ) {
        switch kind {
        case .materialize: deliverMaterializeReport(report, for: id)
        case .writeBack: deliverWriteBackReport(report, for: id)
        default: break // `reportsToItsGesture` already said no
        }
    }

    /// Remove any **staged subtree** a finished pack was reading.
    ///
    /// A folder that is not on this disk is brought down whole before it can be packed (PLAN.md §4 ▸
    /// *Smaller than a milestone*), and unlike a staged *file* it is deliberately not adopted into
    /// `RemoteFileCache` — a tree cannot be checked for staleness by a size and a date, and it can be
    /// gigabytes. So nothing else would ever remove it: the cache clears its root at **launch**,
    /// which for a copy nobody may reuse is a whole session of somebody's disk.
    ///
    /// The job carries the answer, so this needs no bookkeeping and no id to pair against: which of
    /// its sources this app staged is ``RemoteFileCache/sweepStagedTrees(_:)``'s to tell.
    private func sweepStagedTrees(of kind: FileOperation.Kind) {
        let sources: [PackSource]
        switch kind {
        case let .pack(job): sources = job.sources
        case let .plainPack(job): sources = job.sources
        default: return
        }
        RemoteFileCache.sweepStagedTrees(sources.map { URL(fileURLWithPath: $0.onDiskPath) })
    }

    func refreshPanes() {
        leftPanel.refreshCurrentDirectory()
        rightPanel.refreshCurrentDirectory()
    }

    /// Whether `kind` writes one archive, and so reports through `presentPackOutcome` and words its
    /// failure as the archive's. An exhaustive `switch`, as ``reportsToItsGesture(_:)`` is, so the
    /// next kind added is a decision here rather than a silent fall into "Couldn't move".
    nonisolated static func isPack(_ kind: FileOperation.Kind) -> Bool {
        switch kind {
        case .pack, .plainPack: true
        case .copy, .move, .checksum, .attributes, .materialize, .writeBack, .matroskaRewrite,
             .metadataBatch: false
        }
    }

    private func reportFailures(_ report: OperationReport, kind: FileOperation.Kind) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        // Whole sentences per branch rather than a spliced verb (docs/NOTES.md).
        let name = report.failures[0].path.lastComponent
        let count = report.failures.count
        let single = count == 1
        if Self.isPack(kind) {
            // One sentence whatever went wrong, because a pack has exactly one product: there is
            // no list of items here, and the archive either landed or did not. Without this the
            // `else` below would call it a failed *move*, which is this project's own warning
            // about a fallback branch being the most misleading option available.
            alert.messageText = String(
                localized: "Couldn’t create the archive “\(name)”",
                comment: "Pack failure title; %@ is the archive's name."
            )
        } else if case .checksum = kind {
            // A checksum's only failure path is the manifest file itself — it moves nothing, so
            // there is never a list of items here, and `presentChecksumOutcome` has already said
            // what the job produced.
            alert.messageText = String(
                localized: "Couldn’t write “\(name)”",
                comment: "Checksum failure title when the manifest can't be written; %@ is its name."
            )
        } else if kind == .copy {
            alert.messageText = single
                ? String(
                    localized: "Couldn’t copy “\(name)”",
                    comment: "Copy failure for one item; %@ is its name."
                )
                : String(
                    localized: "Couldn’t copy \(count) items",
                    comment: "Copy failure for several items; %lld is the count."
                )
        } else {
            alert.messageText = single
                ? String(
                    localized: "Couldn’t move “\(name)”",
                    comment: "Move failure for one item; %@ is its name."
                )
                : String(
                    localized: "Couldn’t move \(count) items",
                    comment: "Move failure for several items; %lld is the count."
                )
        }
        // Reuse the pane's error phrasing (pure — it only switches on the error). A pack's failure
        // is about the archive's path, so a file standing where a typed folder would go is named,
        // as F7's sentence names it.
        let failure = report.failures[0]
        alert.informativeText = Self.isPack(kind)
            ? leftPanel.describeCreateFailure(failure.error, making: failure.path)
            : leftPanel.describe(failure.error)
        alert.addButton(withTitle: String(
            localized: "OK",
            comment: "Dismiss button on a file-operation failure alert."
        ))
        alert.enableEscapeToCancel()
        alert.offerFullDiskAccessSettings()
        // A job that finished minutes after it was queued — see `beginSheetIfVisible`.
        alert.beginSheetIfVisible(over: window)
    }

    // MARK: - Queue-bar controls

    func togglePause() {
        let queue = queue
        let shouldPause = !lastPaused
        Task {
            if shouldPause { await queue.pause() } else { await queue.resume() }
        }
    }

    func cancelAllJobs() {
        let queue = queue
        Task { await queue.cancelAll() }
    }

    /// Cancel one job from the queue bar's per-job list. A waiting job is dropped; a running
    /// one unwinds through the engine's normal cancel (partial file cleaned up).
    func cancelJob(_ id: OperationJobID) {
        let queue = queue
        Task { await queue.cancel(id) }
    }
}
