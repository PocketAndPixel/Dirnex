import AppKit
import DirnexCore

/// The Video tab: what a film holds, read from its own headers (PLAN.md §M46 ▸ Slice 1).
///
/// **Last of the tabs, so ⌘1 to ⌘4 still pick the four every item has** (`TabShortcuts` picks by
/// position). It appears for a name a reader here knows, and fills once the read is done: the read is
/// a few headers, but over a share it is a few round trips, and the sheet does not wait for them. A
/// file the name promised and the bytes do not deliver says so in the tab rather than taking it away.
///
/// A placeholder whose bytes are still in the cloud is left alone: reading its headers would download
/// it, which Get Info has no business doing.
extension AttributesController {
    /// The names Get Info reads as films. Matroska's sound-only `.mka` and an `.m4a` have the Audio tab
    /// (``AttributesController+Sound``).
    static let filmExtensions: Set<String> = [
        "mkv", "mk3d", "webm", "mp4", "m4v", "mov", "qt", "3gp", "3g2", "avi", "divx", "wmv", "asf"
    ]

    /// Whether the item gets a Video tab.
    var offersFilmTab: Bool {
        snapshot.entry.kind == .file && !snapshot.entry.isDataless && !snapshot.isSymlink
            && Self.filmExtensions.contains(
                (snapshot.entry.name as NSString).pathExtension.lowercased()
            )
    }

    /// The tab's content: a note while the headers are read, then the film's facts and its tracks.
    func makeFilmTab() -> NSView {
        makeMediaTab(
            reading: String(
                localized: "Reading the film’s tracks…",
                comment: "Get Info's Video tab, while the film's headers are being read."
            ),
            failure: String(
                localized: "Couldn’t read this film’s tracks.",
                comment: "Get Info's Video tab, when the file is damaged or not the film its name says."
            ),
            read: { [editable = canEditFilm] in try FilmRead(url: $0, editable: editable) },
            pane: { $0.makeFilmPane($1) }
        )
    }

    /// Whether the film's metadata can be changed here: a file on this disk, a share's included, whose
    /// container turns out to be Matroska, WebM, MP4 or MOV (PLAN.md §M46 ▸ Slices 4 and 7).
    var canEditFilm: Bool {
        snapshot.entry.path.backend == .local && canEdit
    }

    /// A media tab: `reading` while `read` runs off the main thread, then what `pane` makes of its
    /// result, or `failure` when it throws. The Video, Audio, Image, PDF and App tabs differ only in what
    /// they read and show.
    func makeMediaTab<Payload: Sendable>(
        reading: String,
        failure: String,
        read: @escaping @Sendable (URL) throws -> Payload,
        pane: @escaping @MainActor (AttributesController, Payload) -> NSView
    ) -> NSView {
        let container = NSView()
        show(
            AttributeRow.pane([AttributeRow.note(reading)], width: Self.contentWidth),
            in: container
        )

        let url = URL(fileURLWithPath: snapshot.entry.path.path)
        Task { [weak self, weak container] in
            let result = await BlockingWork.run { () -> Result<Payload, any Error> in
                Result { try read(url) }
            }
            guard let self, let container else { return }
            switch result {
            case let .success(payload): show(pane(self, payload), in: container)
            case .failure:
                show(
                    AttributeRow.pane([AttributeRow.note(failure)], width: Self.contentWidth),
                    in: container
                )
            }
        }
        return container
    }

    /// The facts on top, then the tracks. A Matroska, WebM, MP4 or MOV film's title is a field, and the
    /// track selected in the list has its fields under it.
    private func makeFilmPane(_ read: FilmRead) -> NSView {
        let details = read.details
        let table = details.tracks.isEmpty ? nil : MediaTrackTableController(tracks: details.tracks)
        mediaTrackTable = table
        var editor: FilmMetadataEditor?
        if let editing = read.editing, let table {
            editor = FilmMetadataEditor(
                path: snapshot.entry.path.path,
                witness: editing.witness,
                metadata: editing.metadata,
                table: table
            )
        }
        filmEditor = editor
        editor?.onChange = { [weak self] in self?.refreshSaveEnabled() }

        var rows = editor.map { [$0.makeTitleRow()] } ?? []
        rows += makeFormatRows(details) + makeProvenanceRows(details, includesTitle: editor == nil)
        if let table {
            rows.append(table.makeView(
                width: AttributesControllerLayout.noteWidth,
                height: AttributesControllerLayout.mediaTableHeight
            ))
        }
        rows += editor?.makeTrackRows() ?? []
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// The container, the length and the whole file's bit rate.
    func makeFormatRows(_ details: MediaDetails) -> [NSView] {
        var rows: [NSView] = [AttributeRow.make(
            label: String(
                localized: "Container:",
                comment: "Get Info's Video and Audio tabs: the file's format."
            ),
            value: details.container.displayName
        )]
        if let duration = details.duration, duration.isFinite, duration > 0 {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Duration:",
                    comment: "Get Info's Video and Audio tabs: how long the film or the sound runs."
                ),
                value: FilmDetailsText.duration(duration)
            ))
        }
        if let rate = details.overallBitRate(fileSize: UInt64(max(0, snapshot.entry.byteSize))) {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Bit rate:",
                    comment: "Get Info's Video and Audio tabs: the whole file's bits a second, all tracks together."
                ),
                value: FilmDetailsText.bitRate(rate)
            ))
        }
        return rows
    }

    /// The title, when it was made, and what made it: as much of each as the file says. The Audio tab
    /// shows the title among the tags, and asks for the rest alone.
    func makeProvenanceRows(_ details: MediaDetails, includesTitle: Bool = true) -> [NSView] {
        var rows: [NSView] = []
        if includesTitle, let title = details.title, !title.isEmpty {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Title:",
                    comment: "Get Info's Video, Audio, Image and PDF tabs: the title the file gives itself."
                ),
                value: title
            ))
        }
        if let date = details.encodedDate {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Encoded:",
                    comment: "Get Info's Video and Audio tabs: when the file says it was made."
                ),
                value: date.formatted(date: .abbreviated, time: .shortened)
            ))
        }
        if let application = details.writingApp, !application.isEmpty {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Application:",
                    comment: "Get Info's Video, Audio, Image and PDF tabs: the program that wrote the file."
                ),
                value: application
            ))
        }
        if let library = details.muxingApp, !library.isEmpty, library != details.writingApp {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Library:",
                    comment: "Get Info's Video and Audio tabs: the library under the writing program, \"libebml\"."
                ),
                value: library
            ))
        }
        return rows
    }

    /// Puts `content` in `container` in place of whatever was there, edge to edge.
    func show(_ content: NSView, in container: NSView) {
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
}

/// What the Video tab reads off the main thread: the film's details, and for a Matroska, WebM, MP4 or MOV
/// film that can be changed here, its metadata as the editor starts from.
struct FilmRead: Sendable {
    struct Editing: Sendable {
        let metadata: FilmFields
        /// Taken before the read, so a write while the tab read the film is found at Save.
        let witness: ArchiveUndoWitness?
    }

    let details: MediaDetails
    let editing: Editing?

    init(url: URL, editable: Bool) throws {
        let witness = ArchiveUndoWitness.current(ofFileAt: url.path)
        let source = try FileByteSource(url: url)
        details = try MediaDetails(source: source)
        // The list's rows are the file's tracks in its order, which the editor relies on.
        let fields = editable ? Self.fields(of: source, container: details.container) : nil
        if let fields, fields.trackCount == details.tracks.count {
            editing = Editing(metadata: fields, witness: witness)
        } else {
            editing = nil
        }
    }

    /// The film's fields as the editor starts from, `nil` for a container it does not change.
    private static func fields(of source: FileByteSource, container: MediaContainer) -> FilmFields? {
        switch container {
        case .matroska, .webM:
            (try? MatroskaFile(source: source)).map { .matroska(MatroskaMetadata($0)) }
        case .mpeg4, .quickTime:
            (try? MP4File(source: source)).map { .mp4(MP4FilmMetadata($0)) }
        default:
            nil
        }
    }
}
