import AppKit
import DirnexCore

/// The name column's icons (2026-11-11): a folder's own icon, and with View ▸ Show Icon Previews a
/// picture of an image's, a movie's or a PDF's content, the way Finder's list view draws them, or the
/// Photos library's own picture of one of its photos.
/// `RowIcon` decides which a row gets; `RowIconLoader` loads the images off the main thread, and this
/// pane draws a placeholder until then and swaps the image in on the rows that are on screen.
///
/// An arrival (``applyArrivedRowIcons(_:)``) puts in the images that came, and only then asks again for
/// the other rows on screen. In that order because a cache under memory pressure can let an image go
/// before its row is asked: when an arrival only asked, such a row got its placeholder back and another
/// load, whose arrival asked again, and the icons blinked several times a second (2026-11-17,
/// `RowIconLoader`). The asking stays, for a row whose request the loader's full queue dropped, and it
/// takes nothing down: a row already drawing its image is answered with that image.
extension PanelViewController {
    /// What `entry`'s row draws until a loaded image is in, and the key that image is loaded under,
    /// `nil` for a row that only ever draws the placeholder.
    func rowIconRequest(for entry: FileEntry) -> (placeholder: NSImage, key: RowIconLoader.Key?) {
        let icon = RowIcon.of(
            entry,
            mounts: MountTable.current(),
            pictureSide: AppPreferences.shared.showIconPreviews ? surface.iconSize : nil
        )
        let placeholder = FileIconProvider.placeholder(for: icon, side: surface.iconSize)
        let kind: RowIconLoader.Kind
        switch icon {
        case .item: kind = .item
        case .thumbnail: kind = .thumbnail
        case .photo: kind = .photo
        case .folder, .type: return (placeholder, nil)
        }
        let key = RowIconLoader.shared.key(
            for: entry,
            kind: kind,
            pointSize: surface.iconSize,
            scale: surface.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2,
            appearance: surface.effectiveAppearance
        )
        return (placeholder, key)
    }

    /// Put `entry`'s icon in the view its row shows it in, asking the loader for it: the loaded image
    /// if it is in, the placeholder and a load otherwise.
    func applyRowIcon(to imageView: NSImageView?, for entry: FileEntry) {
        if let libraryIcon = iCloudLibraryIcon(for: entry) {
            imageView?.image = libraryIcon
            return
        }
        let request = rowIconRequest(for: entry)
        imageView?.image = request.key.flatMap { RowIconLoader.shared.image(for: $0) }
            ?? request.placeholder
    }

    // MARK: - Command (dispatched to the focused pane via the responder chain)

    /// View ▸ Show Icon Previews. App-wide, like Show Tags: every pane follows the preference's own
    /// notification rather than being reached from here.
    @objc func toggleShowIconPreviews(_ sender: Any?) {
        AppPreferences.shared.toggleShowIconPreviews()
    }

    // MARK: - Keeping up to date

    func observeRowIcons() {
        let center = NotificationCenter.default
        center.addObserver(
            self,
            selector: #selector(rowIconsDidLoad),
            name: RowIconLoader.didLoadNotification,
            object: nil
        )
        for name in [
            RowIconLoader.keysDidChangeNotification,
            AppPreferences.showIconPreviewsDidChange,
            FileIconProvider.typeIconsDidChange
        ] {
            center.addObserver(
                self,
                selector: #selector(rowIconsNeedAsking),
                name: name,
                object: nil
            )
        }
    }

    @objc private func rowIconsDidLoad(_ notification: Notification) {
        applyArrivedRowIcons(RowIconLoader.arrivals(in: notification))
    }

    @objc private func rowIconsNeedAsking(_ notification: Notification) {
        refreshVisibleRowIcons()
    }

    /// Put each image that has just arrived in the row on screen it is for, and ask again for every
    /// other row on screen (see the type's comment).
    func applyArrivedRowIcons(_ arrivals: [RowIconLoader.Key: NSImage]) {
        forEachVisibleIcon { imageView, entry in
            if iCloudLibraryIcon(for: entry) == nil,
               let key = rowIconRequest(for: entry).key,
               let image = arrivals[key] {
                imageView.image = image
            } else {
                applyRowIcon(to: imageView, for: entry)
            }
        }
    }

    /// Ask again for the icon of every row on screen and put it in the row. Only the image
    /// changes, so nothing is reloaded: the cursor, the marks and an open rename field stay as they
    /// are. A row off screen is asked when it is drawn.
    func refreshVisibleRowIcons() {
        forEachVisibleIcon { imageView, entry in applyRowIcon(to: imageView, for: entry) }
    }

    /// The icon view and entry of every row on screen that has both, `..` left out.
    private func forEachVisibleIcon(_ body: (NSImageView, FileEntry) -> Void) {
        for row in surface.visibleRows {
            guard !isParentRow(row),
                  let index = entryIndex(forRow: row),
                  let entry = panel.displayedEntry(at: index),
                  let imageView = surface.iconView(atRow: row)
            else { continue }
            body(imageView, entry)
        }
    }
}
