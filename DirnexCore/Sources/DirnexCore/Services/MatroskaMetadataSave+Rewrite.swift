import Foundation

/// The rewrite half of `MatroskaMetadataSave` (PLAN.md §M46 ▸ Slice 4): an edit the head has no room for,
/// once the user has said yes to writing the whole file again.
extension MatroskaMetadataSave {
    /// Writes the file at `path` again whole with the metadata `edited`, and puts the new file in its
    /// place. `witness` is the file as it was read, `nil` to skip that check. `undoCopy` says where the
    /// old file is kept for ⌘Z, `nil` for a rewrite that cannot be undone; it is asked just before the
    /// swap, so the journal's snapshots it names are the ones live then and not when the job was queued.
    /// `modified` is a modification date to give the new file, for a Save that also set one; `nil` lets
    /// the date move. `progress` hears the bytes written and the new file's length, and stops the
    /// rewrite by answering `false`.
    ///
    /// The file is read while the new one is written, outside any coordination, since a film takes
    /// minutes over a share; its stamp is checked again before the swap, so a write made meanwhile is
    /// found and nothing is replaced. An edit that turns out to fit after all is saved in place.
    /// Blocking; call it off the main thread.
    /// Why a film the user could not write in place is not written whole either, or `nil` when it can
    /// be: a read-only or locked film is replaced through its folder otherwise, which the folder allows.
    /// The in-place write meets the same refusal when it opens the film for writing.
    static func writeRefusal(at path: String) -> Failure? {
        access(path, W_OK) == 0 ? nil : .failed(.fromErrno(errno, path: .local(path)))
    }

    public static func rewrite(
        _ edited: MatroskaMetadata,
        fileAt path: String,
        expecting witness: ArchiveUndoWitness?,
        undoCopy: () -> ComparedFileSave.UndoCopy?,
        modified: Date? = nil,
        progress: @escaping (_ written: UInt64, _ total: UInt64) -> Bool = { _, _ in true }
    ) -> Result<Outcome, Failure> {
        // `replaceItemAt` replaces a symlink rather than the file it names.
        let path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        if let witness, !witness.matchesFile(at: path) { return .failure(.changedSinceRead) }
        guard let before = FileStamp.current(ofFileAt: path),
              let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
              let file = try? MatroskaFile(source: source)
        else { return .failure(.unreadable) }
        let rewrite: MatroskaRewrite
        do {
            switch try MatroskaEditPlan(edited, for: file) {
            case .unchanged: return .success(.unchanged)
            case .inPlace: return saveInPlace(edited, toFileAt: path, expecting: before.witness)
            case let .rewrite(plan): rewrite = plan
            }
            if let refusal = writeRefusal(at: path) { return .failure(refusal) }
        } catch let refusal as MatroskaEditRefusal {
            return .failure(.refused(refusal))
        } catch {
            return .failure(.unreadable)
        }
        let url = URL(fileURLWithPath: path)
        let temporary = url.deletingLastPathComponent()
            .appendingPathComponent(".\(url.lastPathComponent).dirnex-\(UUID().uuidString)")
        let total = rewrite.length
        do {
            try rewrite.write(from: source, toFileAt: temporary.path) { progress($0, total) }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            if error is CancellationError { return .failure(.cancelled) }
            let code = (error as? POSIXError)?.code.rawValue ?? EIO
            return .failure(.failed(.fromErrno(code, path: .local(path))))
        }
        guard rewrittenFile(at: temporary.path, readsAs: edited, original: file, rewrite: rewrite) else {
            try? FileManager.default.removeItem(at: temporary)
            return .failure(.notReadBack)
        }
        return swap(temporary, into: path, before: before, undoCopy: undoCopy(), modified: modified)
    }

    /// Puts the rewritten file in place of the old one, keeping the old one for ⌘Z first.
    private static func swap(
        _ temporary: URL,
        into path: String,
        before: FileStamp,
        undoCopy: ComparedFileSave.UndoCopy?,
        modified: Date?
    ) -> Result<Outcome, Failure> {
        guard before.matchesFile(at: path) else {
            try? FileManager.default.removeItem(at: temporary)
            return .failure(.changedSinceRead)
        }
        let snapshot = undoCopy?.store.capture(archiveAt: path, live: undoCopy?.live ?? [])
        let swapped = CoordinatedFileWrite.run(path) { path -> Failure? in
            guard before.matchesFile(at: path) else { return .changedSinceRead }
            do {
                _ = try FileManager.default.replaceItemAt(
                    URL(fileURLWithPath: path),
                    withItemAt: temporary
                )
                return nil
            } catch {
                let code = ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError)
                    .map { Int32($0.code) } ?? EIO
                return .failed(.fromErrno(code, path: .local(path)))
            }
        }
        guard let swapped, swapped == nil else {
            try? FileManager.default.removeItem(at: temporary)
            if let snapshot { undoCopy?.store.discard(snapshot.snapshot) }
            return .failure(swapped.flatMap(\.self) ?? .heldByAnotherApp)
        }
        if let modified { setModification(modified, ofFileAt: path) }
        guard let snapshot, let current = ArchiveUndoWitness.current(ofFileAt: path) else {
            if let snapshot { undoCopy?.store.discard(snapshot.snapshot) }
            return .success(.saved(undo: nil))
        }
        return .success(.saved(undo: .restoreArchive(
            archive: .local(path),
            snapshot: .local(snapshot.snapshot),
            expected: current,
            restored: snapshot.restored
        )))
    }

    /// Gives the file at `path` the modification date `date`, leaving its access date alone. Cut to the
    /// microsecond, as `FileAttributeIO`'s `utimes` cuts it, so the date reads back as Get Info set it.
    private static func setModification(_ date: Date, ofFileAt path: String) {
        let interval = date.timeIntervalSince1970
        let seconds = interval.rounded(.down)
        let microseconds = Int((interval - seconds) * 1_000_000)
        var times = [
            timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)),
            timespec(tv_sec: Int(seconds), tv_nsec: microseconds * 1000)
        ]
        _ = utimensat(AT_FDCWD, path, &times, 0)
    }

    /// Whether the rewritten file at `path` reads as the edit asked, with its tracks and its
    /// information otherwise as they were, its clusters where the plan put them, the same number of
    /// cues each landing on a cluster, and the same statistics at its end.
    static func rewrittenFile(
        at path: String,
        readsAs edited: MatroskaMetadata,
        original: MatroskaFile,
        rewrite: MatroskaRewrite
    ) -> Bool {
        guard let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
              source.length == rewrite.length,
              let file = try? MatroskaFile(source: source),
              readsAsEdited(file, edited: edited, original: original, inPlace: false),
              file.firstClusterOffset == rewrite.firstClusterOffset,
              (try? file.trackStatistics()) == (try? original.trackStatistics())
        else { return false }
        let oldCues = (try? original.cues()) ?? []
        guard let newCues = try? file.cues(), newCues.count == oldCues.count else { return false }
        return cuesLandOnClusters(newCues, in: file) && firstClusterMatches(file, original)
    }

    /// Whether a sample of the cues, the first and the last among them, each names the start of a cluster.
    private static func cuesLandOnClusters(_ cues: [MatroskaCuePoint], in file: MatroskaFile) -> Bool {
        let offsets = cues.flatMap { $0.positions.map(\.clusterOffset) }
        guard !offsets.isEmpty else { return true }
        let step = max(1, offsets.count / 64)
        var sample = Set(stride(from: 0, to: offsets.count, by: step).map { offsets[$0] })
        sample.insert(offsets[offsets.count - 1])
        var reader = EBMLReader(source: file.source)
        return sample.allSatisfy { offset in
            (try? reader.element(at: offset))?.id == MatroskaHead.cluster
        }
    }

    /// Whether the first cluster's opening bytes, up to 4 KiB of it, are the old file's. Only the
    /// cluster's own: past a short one come the cues, which the rewrite wrote anew.
    private static func firstClusterMatches(_ file: MatroskaFile, _ original: MatroskaFile) -> Bool {
        guard let new = file.firstClusterOffset, let old = original.firstClusterOffset else {
            return file.firstClusterOffset == original.firstClusterOffset
        }
        var reader = EBMLReader(source: original.source)
        guard let cluster = try? reader.element(at: old), let end = cluster.end else { return false }
        let count = Int(min(4096, end - old))
        return (try? file.source.read(at: new, count: count)) == (
            try? original.source.read(at: old, count: count)
        )
    }
}
