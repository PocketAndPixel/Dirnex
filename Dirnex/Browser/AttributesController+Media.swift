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
    /// The names Get Info reads as films. Matroska's sound-only `.mka` and an `.m4a` wait for Slice 2's
    /// Audio tab.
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
        let container = NSView()
        show(AttributeRow.pane([AttributeRow.note(String(
            localized: "Reading the film’s tracks…",
            comment: "Get Info's Video tab, while the film's headers are being read."
        ))], width: Self.contentWidth), in: container)

        let url = URL(fileURLWithPath: snapshot.entry.path.path)
        Task { [weak self, weak container] in
            let result = await BlockingWork.run { () -> Result<MediaDetails, any Error> in
                Result { try MediaDetails(source: FileByteSource(url: url)) }
            }
            guard let self, let container else { return }
            switch result {
            case let .success(details): show(makeFilmPane(details), in: container)
            case .failure:
                show(AttributeRow.pane([AttributeRow.note(String(
                    localized: "Couldn’t read this film’s tracks.",
                    comment: "Get Info's Video tab, when the file is damaged or not the film its name says."
                ))], width: Self.contentWidth), in: container)
            }
        }
        return container
    }

    /// The facts on top, then the tracks.
    private func makeFilmPane(_ details: MediaDetails) -> NSView {
        var rows: [NSView] = [AttributeRow.make(
            label: String(
                localized: "Container:",
                comment: "Get Info's Video tab: the film's file format."
            ),
            value: details.container.displayName
        )]
        if let duration = details.duration, duration.isFinite, duration > 0 {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Duration:",
                    comment: "Get Info's Video tab: how long the film runs."
                ),
                value: FilmDetailsText.duration(duration)
            ))
        }
        if let rate = details.overallBitRate(fileSize: UInt64(max(0, snapshot.entry.byteSize))) {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Bit rate:",
                    comment: "Get Info's Video tab: the whole file's bits a second, all its tracks together."
                ),
                value: FilmDetailsText.bitRate(rate)
            ))
        }
        rows += makeProvenanceRows(details)
        if !details.tracks.isEmpty {
            let table = MediaTrackTableController(tracks: details.tracks)
            mediaTrackTable = table
            rows.append(table.makeView(
                width: AttributesControllerLayout.noteWidth,
                height: AttributesControllerLayout.mediaTableHeight
            ))
        }
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// The title, when it was made, and what made it: as much of each as the file says.
    private func makeProvenanceRows(_ details: MediaDetails) -> [NSView] {
        var rows: [NSView] = []
        if let title = details.title, !title.isEmpty {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Title:",
                    comment: "Get Info's Video tab: the title the file gives the film."
                ),
                value: title
            ))
        }
        if let date = details.encodedDate {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Encoded:",
                    comment: "Get Info's Video tab: when the file says it was made."
                ),
                value: date.formatted(date: .abbreviated, time: .shortened)
            ))
        }
        if let application = details.writingApp, !application.isEmpty {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Application:",
                    comment: "Get Info's Video tab: the program that wrote the file, \"mkvmerge v88.0\"."
                ),
                value: application
            ))
        }
        if let library = details.muxingApp, !library.isEmpty, library != details.writingApp {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Library:",
                    comment: "Get Info's Video tab: the library under the program that wrote the file, \"libebml\"."
                ),
                value: library
            ))
        }
        return rows
    }

    /// Puts `content` in `container` in place of whatever was there, edge to edge.
    private func show(_ content: NSView, in container: NSView) {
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
