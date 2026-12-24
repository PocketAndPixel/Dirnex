import AppKit
import DirnexCore
import UniformTypeIdentifiers

/// Row-rendering helpers: human-readable size/date strings and per-extension file
/// icons. All main-actor state (formatters, icon cache) lives here so cell setup in
/// the panel stays declarative.
@MainActor
enum FileFormatting {
    private static let byteFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()

    /// Size column text. A file shows its own byte size. A directory shows a dash until
    /// a recursive total has been computed for it (Space-on-dir, PLAN.md §M1), then that
    /// byte count — Total Commander's in-place directory sizing.
    ///
    /// `state` carries the two things a byte count cannot say, and both exist only because a walk
    /// over a server is slow and billed rather than instant (PLAN.md §M21 Slice 11): that one is
    /// **running**, which locally is over before a frame is drawn and remotely takes seconds per
    /// folder, and that one **gave up** at its budget, which must not draw the same dash as "never
    /// measured" — the user would press Space again and spend the whole budget a second time.
    ///
    /// Both are glyphs rather than words on purpose. This column's width is measured against byte
    /// counts, and a phrase here would be the fixed-width-control trap from docs/NOTES.md ▸
    /// Localization in the one place there is no room to grow: prose belongs where its length is
    /// free, which for the give-up is ``sizeToolTip(for:state:)``.
    static func sizeString(
        for entry: FileEntry,
        computedSize: Int64? = nil,
        state: DirectorySizeDisplayState = .idle
    ) -> String {
        if entry.isDirectoryLike {
            if let computedSize { return byteFormatter.string(fromByteCount: computedSize) }
            switch state {
            case .measuring: return "…"
            case .gaveUp: return "?"
            case .idle: return "—"
            }
        }
        return byteFormatter.string(fromByteCount: entry.byteSize)
    }

    /// What the size cell explains on hover, or `nil` when there is nothing to explain.
    ///
    /// The `?` is a symbol nobody has been taught, and the status line that teaches it expires after
    /// four seconds while the marker stays on the row indefinitely — so without this the glyph is
    /// permanently unexplained for anyone who looked away. A tooltip is the one surface here whose
    /// length is genuinely free: it wraps, it is not in a column, and it is not competing with a
    /// folder name of unbounded length, which is what makes the status line's own truncation
    /// survivable rather than fatal (PLAN.md §M21 Slice 11).
    ///
    /// `.measuring` deliberately gets none. It lasts seconds and says what it means — a tooltip
    /// nobody can hover in time is noise, and it would have to be cleared again a moment later.
    static func sizeToolTip(for entry: FileEntry, state: DirectorySizeDisplayState) -> String? {
        guard entry.isDirectoryLike, state == .gaveUp else { return nil }
        return String(
            localized: """
            Measuring stopped: this folder holds more folders than Dirnex counts over a network \
            connection. Press Space to try again.
            """,
            comment: """
            Tooltip on a folder whose recursive size over a server gave up at its budget, \
            explaining the “?” in the size column. Length is free here — it wraps.
            """
        )
    }

    static func byteString(_ bytes: Int64) -> String {
        byteFormatter.string(fromByteCount: bytes)
    }

    /// Date column text — or the same dash the size column uses, for a row whose backend has no
    /// date to give.
    ///
    /// Caught by browsing a real bucket: an S3 folder is a *common prefix* rather than an object,
    /// so it carries no `LastModified`, and formatting `FileEntry.unknownDate` drew
    /// **01.01.1, 02:02** — which reads as a corrupt timestamp rather than as an absent one, and
    /// which no test could see, since every assertion in this area is about the shapes a *real*
    /// date takes.
    ///
    /// `listing` is the date the column holds: the modification date, or in Recents when the file was
    /// last opened (`ListingDate`). A row with no such date gets the dash either way.
    static func dateString(for entry: FileEntry, in listing: ListingDate = .modified) -> String {
        guard let date = listing.date(of: entry) else { return "—" }
        return dateFormatter.string(from: date)
    }

    /// Every shape `dateString(for:)` can take in the current region — what a caller sizing the Date
    /// column measures (`DateColumnMetrics`).
    ///
    /// Sampled through the **same** formatter the rows use rather than reasoned about. A
    /// `.short`/`.short` date is region data and its shape is not ours to predict: measured, `de_DE`
    /// renders `28.12.25, 22:58` where `ko_KR` renders `2025. 12. 28. 오후 10:58` and `fi_FI` puts a
    /// word in the middle (`28.12.2025 klo 22.58`). A second formatter here would be a second
    /// definition of what a row shows, and the two would drift the first time either changed.
    ///
    /// Every month, because a region is free to spell one; both halves of the clock, for the AM/PM
    /// regions; a two-digit day, hour and minute, since those are the widest a numeric field gets.
    static var dateStringShapes: [String] {
        var components = DateComponents()
        components.year = 2025
        components.day = 28
        components.minute = 58
        let calendar = Calendar(identifier: .gregorian)
        return (1...12).flatMap { month in
            [10, 22].compactMap { hour -> String? in
                components.month = month
                components.hour = hour
                return calendar.date(from: components).map { dateFormatter.string(from: $0) }
            }
        }
    }
}

/// The icons a row can draw without reading the item: the generic folder and each type's, one shared
/// image per type so scrolling a huge directory never re-hits the workspace icon service per row. A
/// row's own icon and a picture of its content come from `RowIconLoader`, with these standing in
/// until they arrive.
@MainActor
enum FileIconProvider {
    private static var cache: [String: NSImage] = [:]
    private static let folderIcon = NSWorkspace.shared.icon(for: .folder)

    /// Icon for the synthetic `..` parent row. A plain folder icon — the `..` label
    /// carries the meaning, matching how Finder and Total Commander render it.
    static let parentIcon = folderIcon

    /// The icon `entry`'s name and kind give it, with nothing read: a server's row, or a panel about
    /// one. A package keeps its type, so an application on a server is drawn as one.
    static func icon(for entry: FileEntry) -> NSImage {
        placeholder(for: RowIcon.of(entry, mounts: [], pictureSide: nil))
    }

    /// What a row draws for `icon` without reading the item, and until a read has landed.
    static func placeholder(for icon: RowIcon) -> NSImage {
        switch icon {
        case .folder: folderIcon
        case let .item(packageType): packageType.map(typeIcon) ?? folderIcon
        case let .type(type), let .thumbnail(fallback: type), let .photo(fallback: type): typeIcon(
                type
            )
        }
    }

    /// The same for a surface drawing its icons `side` points wide. The system's icons come 32 points
    /// wide, which is more than any row draws and which a view draws no larger than it is, so a tile
    /// asks for a copy at its own size. It is drawn from the icon's own large pictures, not enlarged.
    static func placeholder(for icon: RowIcon, side: CGFloat) -> NSImage {
        let image = placeholder(for: icon)
        guard side > image.size.width else { return image }
        let key = SizedIcon(image: ObjectIdentifier(image), side: side)
        if let cached = sizedCache[key] { return cached.copy }
        guard let copy = image.copy() as? NSImage else { return image }
        copy.size = NSSize(width: side, height: side)
        sizedCache[key] = (image, copy)
        return copy
    }

    private struct SizedIcon: Hashable {
        let image: ObjectIdentifier
        let side: CGFloat
    }

    /// Each copy with the image it is of, which is kept so that nothing else can be given its identifier.
    private static var sizedCache: [SizedIcon: (original: NSImage, copy: NSImage)] = [:]

    /// Posted when ``forgetTypeIcons()`` has run, so every pane asks again for its visible rows.
    static let typeIconsDidChange = Notification.Name("Dirnex.typeIconsDidChange")

    /// Ask again for every type's icon: after this app changed a type's default application, and
    /// whenever the app comes to the front.
    ///
    /// macOS draws a type with the document icon its default application declares for it: `.m4v`
    /// drew the system's page with a video glyph while TV opened it, and VLC's cone once VLC did
    /// (2026-11-12). It redraws minutes after a change, or not at all while watched, Finder's own
    /// change included, which is macOS's bug. Without asking again, an icon read at launch stayed for
    /// the life of the process, so a relaunch before macOS caught up kept the old icon all session
    /// (seen by Oleg). Asking again after a change and on coming to the front picks up macOS's icon
    /// whenever it does change. Every type is asked rather than the one changed, since a type that
    /// conforms to it can draw the same icon, and asking costs one lookup per type on screen.
    ///
    /// Not Quick Look's `.icon`, which agreed with Finder in every check: tried the same day, it drew
    /// `.m4v` as TV's page for the 15 minutes watched after VLC became the default, as Finder did, so
    /// it does not follow the default application for that type (docs/NOTES.md ▸ Drag and drop).
    static func forgetTypeIcons() {
        cache.removeAll()
        sizedCache.removeAll()
        NotificationCenter.default.post(name: typeIconsDidChange, object: nil)
    }

    private static var activationObserver: NSObjectProtocol?

    /// Forget the type icons each time the app becomes active. Installed on first use rather than
    /// at launch, so nothing here needs `NSApp` before it exists.
    private static func observeActivationOnce() {
        guard activationObserver == nil else { return }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { FileIconProvider.forgetTypeIcons() }
        }
    }

    private static func typeIcon(_ type: UTType) -> NSImage {
        observeActivationOnce()
        if let cached = cache[type.identifier] { return cached }
        let icon = NSWorkspace.shared.icon(for: type)
        cache[type.identifier] = icon
        return icon
    }
}
