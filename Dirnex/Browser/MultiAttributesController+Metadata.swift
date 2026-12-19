import AppKit
import DirnexCore

/// The Image and Audio tabs of Get Info for several items (PLAN.md §M46 ▸ Slice 8): the date taken and the
/// place of the marked photos, and the tags the marked songs share, changed by one job on the window's
/// queue.
///
/// **A tab is offered for the part of the selection it can change** (Oleg, 2026-12-17): the Image tab
/// when a marked file is named as a JPEG, a HEIC, a PNG or a TIFF, the Audio tab when one is named as a
/// FLAC, an MP3 or an M4A, both where both are marked. Each reads its files off the main thread, says how
/// far it has got, and then says how many of the marked items it will change; the other items are left
/// alone. A cloud placeholder is not read, since reading it would download it.
///
/// **Save queues the job after the attributes are written**, with a Modified date the same Save set for
/// it to keep, and the sheet closes (``MultiAttributesController+Editing``). A batch Undo cannot keep is
/// asked about first (``MetadataBatchJob/canUndo(fileCount:totalBytes:budget:)``), and before that one
/// that would replace what a TIFF's later pages say, since it goes into every page
/// (``PhotoPagesQuestion``).
extension MultiAttributesController {
    /// The names whose photos the batch can change: JPEG, HEIC, PNG and TIFF.
    static let batchPhotoExtensions: Set<String> = [
        "jpg",
        "jpeg",
        "jpe",
        "jfif",
        "heic",
        "heif",
        "hif",
        "png",
        "tif",
        "tiff"
    ]
    /// The names whose songs the batch can change: FLAC, MP3, and M4A with its audiobook name.
    static let batchSongExtensions: Set<String> = ["flac", "mp3", "m4a", "m4b"]
    /// How many files one trip off the main thread reads, between two updates of the count.
    static let readChunk = 16

    /// The marked files on this disk named with one of `extensions`, in the order they are marked.
    static func candidates(_ items: [Item], extensions: Set<String>) -> [FileEntry] {
        items.filter { item in
            item.entry.kind == .file && !item.isSymlink && !item.entry.isDataless
                && item.entry.path.backend == .local
                && extensions.contains((item.entry.name as NSString).pathExtension.lowercased())
        }
        .map(\.entry)
    }

    // MARK: - Tabs

    func makePhotoTab() -> NSView {
        makeMetadataTab(
            candidates: photoCandidates,
            reading: MetadataBatchText.readingPhotos,
            read: MetadataBatchRead.photo,
            done: { $0.photosRead($1, in: $2) }
        )
    }

    func makeSoundTab() -> NSView {
        makeMetadataTab(
            candidates: songCandidates,
            reading: MetadataBatchText.readingSongs,
            read: MetadataBatchRead.song,
            done: { $0.songsRead($1, in: $2) }
        )
    }

    /// A tab that says how many of `candidates` it has read while `read` runs off the main thread, a few
    /// at a time, and then shows what `done` makes of the files it could read.
    private func makeMetadataTab<Read: Sendable>(
        candidates: [FileEntry],
        reading: @escaping (Int, Int) -> String,
        read: @escaping @Sendable (FileEntry) -> Read?,
        done: @escaping (MultiAttributesController, [Read], NSView) -> Void
    ) -> NSView {
        let container = NSView()
        let progress = NSTextField(labelWithString: reading(0, candidates.count))
        progress.textColor = .secondaryLabelColor
        Self.fill(container, with: AttributeRow.pane([progress], width: Self.contentWidth))
        metadataReads.append(Task { [weak self] in
            var found: [Read] = []
            for start in stride(from: 0, to: candidates.count, by: Self.readChunk) {
                guard !Task.isCancelled else { return }
                let chunk = Array(candidates[start..<min(start + Self.readChunk, candidates.count)])
                found += await BlockingWork.run { chunk.compactMap(read) }
                progress.stringValue = reading(
                    min(start + Self.readChunk, candidates.count),
                    candidates.count
                )
            }
            guard let self, !Task.isCancelled else { return }
            done(self, found, container)
        })
        return container
    }

    private func photosRead(_ photos: [MetadataBatchRead.Photo], in container: NSView) {
        editablePhotos = photos
        guard !photos.isEmpty else {
            Self.fill(container, with: AttributeRow.pane(
                [AttributeRow.note(MetadataBatchText.noPhotos)], width: Self.contentWidth
            ))
            return
        }
        let dated = photos.compactMap { photo in
            photo.metadata.dateTaken.map { (name: photo.entry.name, date: $0.date) }
        }
        let editor = PhotoBatchEditor(
            summary: PhotoBatchSummary(photos.map(\.metadata)),
            earliestName: dated.min { $0.date < $1.date }?.name,
            latestName: dated.max { $0.date < $1.date }?.name
        )
        editor.onChange = { [weak self] in self?.refreshSaveEnabled() }
        photoEditor = editor
        Self.fill(container, with: AttributeRow.pane(
            changesNote(photos.count) + editor.makeRows(), width: Self.contentWidth
        ))
    }

    private func songsRead(_ songs: [MetadataBatchRead.Song], in container: NSView) {
        editableSongs = songs.map(\.entry)
        guard !songs.isEmpty else {
            Self.fill(container, with: AttributeRow.pane(
                [AttributeRow.note(MetadataBatchText.noSongs)], width: Self.contentWidth
            ))
            return
        }
        let editor = SoundBatchEditor(
            summary: SoundBatchSummary(songs.map(\.metadata)),
            folder: songs.first?.entry.path.parent.map { URL(
                fileURLWithPath: $0.path,
                isDirectory: true
            ) }
        )
        editor.onChange = { [weak self] in self?.refreshSaveEnabled() }
        soundEditor = editor
        Self.fill(container, with: AttributeRow.pane(
            changesNote(songs.count) + editor.makeRows(), width: Self.contentWidth
        ))
    }

    /// "Changes 37 of the 40 marked items.", where the tab changes fewer than are marked.
    private func changesNote(_ count: Int) -> [NSView] {
        guard count < items.count else { return [] }
        return [AttributeRow.note(MetadataBatchText.changes(count, of: items.count))]
    }

    /// Puts `content` in `container` in place of whatever was there, edge to edge.
    private static func fill(_ container: NSView, with content: NSView) {
        container.subviews.forEach { $0.removeFromSuperview() }
        content.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: container.topAnchor),
            content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }

    // MARK: - Save

    /// Whether the two tabs hold nothing they cannot write.
    var metadataIsValid: Bool {
        (photoEditor?.isValid ?? true) && (soundEditor?.isValid ?? true)
    }

    /// The batch the two tabs make, `nil` when neither changes anything or the batch is already queued.
    func metadataPlan() -> MetadataBatchPlan? {
        guard !metadataQueued else { return nil }
        let photo = photoEditor.map(\.edit).flatMap { $0.isEmpty ? nil : $0 }
        let sound = soundEditor.map(\.edit).flatMap { $0.isEmpty ? nil : $0 }
        guard photo != nil || sound != nil else { return nil }
        let changing = Set(
            (photo == nil ? [] : editablePhotos.map(\.entry)) + (sound == nil ? [] : editableSongs)
        )
        return MetadataBatchPlan(
            photo: photo,
            sound: sound,
            files: items.map(\.entry).filter(changing.contains),
            photosLosingPages: photo.map { edit in
                editablePhotos.count { $0.losesPages(to: edit) }
            } ?? 0
        )
    }

    /// Asks before a batch Undo cannot keep; `change` runs on yes.
    func askToChangeWithoutUndo(_ plan: MetadataBatchPlan, then change: @escaping () -> Void) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = MetadataBatchText.withoutUndoTitle
        alert.informativeText = MetadataBatchText.withoutUndoDetail(
            files: plan.files.count,
            size: AttributeFormatting.byteSize(plan.totalBytes)
        )
        alert.addButton(withTitle: MetadataBatchText.changeWithoutUndo)
        alert.addButton(
            withTitle: String(localized: "Cancel", comment: "Button that discards an edit.")
        )
        alert.enableEscapeToCancel()
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { change() }
        }
        if let window = view.window {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }

    /// Queues the batch a Save is committing, once; `modified` is a Modified date the same Save set.
    func queuePendingMetadata(modified: Date?) {
        guard let plan = pendingMetadata, !metadataQueued else { return }
        pendingMetadata = nil
        metadataQueued = true
        enqueueMetadataBatch?(plan.job(modified: modified), plan.files)
    }
}

/// A batch the Image and Audio tabs ask for: what changes, and in which files.
struct MetadataBatchPlan: Equatable {
    let photo: PhotoBatchEdit?
    let sound: SoundBatchEdit?
    /// The files it writes, in the order they are marked.
    let files: [FileEntry]
    /// How many of the photos are TIFFs whose later pages would lose a date taken or a place of their own.
    var photosLosingPages = 0
    /// `false` once the user agreed to a change Undo cannot keep.
    var keepsUndo = true

    var totalBytes: Int64 {
        files.reduce(Int64(0)) { $0 + max(0, $1.byteSize) }
    }

    var canUndo: Bool {
        MetadataBatchJob.canUndo(fileCount: files.count, totalBytes: totalBytes)
    }

    func job(modified: Date?) -> MetadataBatchJob {
        MetadataBatchJob(photo: photo, sound: sound, keepsUndo: keepsUndo, modified: modified)
    }
}

/// What the two tabs read of a marked file off the main thread: the photo ImageIO reads, or the song's
/// tags, where the core can change the file.
enum MetadataBatchRead {
    struct Photo: Sendable {
        let entry: FileEntry
        /// ImageIO's reading, every page of a TIFF in it.
        let details: PhotoDetails
        let metadata: PhotoMetadata

        init(entry: FileEntry, details: PhotoDetails) {
            self.entry = entry
            self.details = details
            metadata = PhotoMetadata(details)
        }

        /// Whether `edit` would replace what a later page says and the first does not.
        func losesPages(to edit: PhotoBatchEdit) -> Bool {
            guard !details.laterPages.isEmpty, let edited = edit.applied(to: metadata) else { return false }
            return details.pagesOverwritten(by: edited) > 0
        }
    }

    struct Song: Sendable {
        let entry: FileEntry
        let metadata: SoundMetadata
    }

    static func photo(_ entry: FileEntry) -> Photo? {
        let path = entry.path.path
        guard PhotoMetadataSave.canEdit(fileAt: path),
              let details = PhotoRead.details(at: URL(fileURLWithPath: path)) else { return nil }
        return Photo(entry: entry, details: details)
    }

    static func song(_ entry: FileEntry) -> Song? {
        let path = entry.path.path
        guard SoundMetadataSave.canEdit(fileAt: path),
              let source = try? FileByteSource(url: URL(fileURLWithPath: path)),
              let details = try? MediaDetails(source: source) else { return nil }
        return Song(entry: entry, metadata: SoundMetadata(details.tags))
    }
}
