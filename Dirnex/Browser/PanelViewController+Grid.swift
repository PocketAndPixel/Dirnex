import AppKit
import DirnexCore

/// The thumbnail grid in a file pane (PLAN.md §M47 Slice 4): which view draws the rows, and what each
/// tile says. The keys, the marks, the cursor and every command are the pane's own and reach the grid
/// through `PaneSurface`, as they reach the list.
extension PanelViewController {
    // MARK: - Command (dispatched to the focused pane via the responder chain)

    /// View ▸ Grid View. Per tab, like Tree View: a grid of pictures in one pane, a list in the other.
    @objc func toggleGridView(_ sender: Any?) {
        toggleViewMode(.grid)
    }

    // MARK: - The view in the scroll view

    func makeGridView() -> GridPaneView {
        let grid = GridPaneView()
        grid.dataSource = self
        grid.inputDelegate = self
        grid.tileSize = AppPreferences.shared.tileSize
        return grid
    }

    /// Put the view that draws the active tab's shape in the scroll view, and say whether that changed
    /// it. The caller draws the rows afterwards: the new view still has whatever it last showed.
    ///
    /// The keyboard goes with it. Taking a view out of its window hands the keyboard to the window,
    /// where every key and command of the pane is dead (measured 2026-12-22).
    /// A name being edited is kept by that, as when the keyboard goes anywhere else.
    @discardableResult
    func installSurface() -> Bool {
        let wantsGrid = viewMode == .grid
        guard wantsGrid != isGridInstalled else { return false }
        let window = view.window
        let hadKeyboard = (window?.firstResponder as? NSView)?.isDescendant(of: surface) == true
        isGridInstalled = wantsGrid
        scrollView.documentView = surface
        (view as? PanelContainerView)?.surface = surface
        if hadKeyboard { window?.makeFirstResponder(surface) }
        return true
    }
}

// MARK: - The size of a tile

/// App-wide, as Row height is, so every pane follows the preference and none sets a size of its own.
extension PanelViewController {
    /// Called once from `viewDidLoad`.
    func observeTileSizePreference() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(tileSizePreferenceChanged),
            name: AppPreferences.tileSizeDidChange,
            object: AppPreferences.shared
        )
    }

    @objc func tileSizePreferenceChanged(_ notification: Notification) {
        guard let preferences = notification.object as? AppPreferences else { return }
        gridView.tileSize = preferences.tileSize
    }

    /// What ⌘+, ⌘− and ⌘0 change here: the size of the tiles, while they have the keyboard. A name open
    /// for typing in the grid counts, since the grid still has it afterwards.
    var tileZoom: TileZoom? {
        let responder = view.window?.firstResponder as? NSView
        guard isGridInstalled, responder?.isDescendant(of: surface) == true else { return nil }
        return TileZoom(preferences: .shared)
    }
}

// MARK: - The tiles

extension PanelViewController: GridPaneDataSource {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        panel.count + parentRowCount
    }

    func collectionView(
        _ collectionView: NSCollectionView,
        itemForRepresentedObjectAt indexPath: IndexPath
    ) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: FileTileItem.identifier, for: indexPath)
        if let tile = (item as? FileTileItem)?.tile { fill(tile, forRow: indexPath.item) }
        return item
    }

    /// `..` is a way out and not a file, so it has a name, a folder's picture and nothing more
    /// (`parentRowCell`).
    func fill(_ tile: FileTileView, forRow row: Int) {
        tile.palette = AppPreferences.shared.palette
        tile.cursor = gridView.cursorLook(forRow: row)
        tile.isDropTarget = gridView.isDropTarget(row)
        guard let index = entryIndex(forRow: row), let entry = panel.displayedEntry(at: index) else {
            let isParent = isParentRow(row)
            tile.content = FileTileContent(name: isParent ? ".." : "")
            tile.pictureView.image = isParent
                ? FileIconProvider.placeholder(for: .folder, side: gridView.iconSize) : nil
            return
        }
        applyRowIcon(to: tile.pictureView, for: entry)
        // A name being typed has a field over it, a little wider than the tile's own and over the
        // badges, so nothing is left under it to show around the edges.
        guard renamingEntryID != entry.path else {
            tile.content = FileTileContent(isMarked: panel.isMarked(entry), isDimmed: entry.isHidden)
            return
        }
        tile.content = FileTileContent(
            name: FileNameDisplay.visible(entry.name),
            isMarked: panel.isMarked(entry),
            isDimmed: entry.isHidden,
            typeColor: typeColor(for: entry),
            tags: tags(for: entry),
            syncStatus: syncStatus(for: entry),
            gitStatus: gitStatus(for: entry)
        )
    }

    func nameBeingEdited(atRow row: Int) -> (name: String, delegate: any NSTextFieldDelegate)? {
        guard let index = entryIndex(forRow: row), let entry = panel.displayedEntry(at: index),
              renamingEntryID == entry.path else { return nil }
        return (FileNameDisplay.visible(entry.name), self)
    }

    func dropPlan(_ info: any NSDraggingInfo, onRow row: Int?) -> DropPlan? {
        dropPlan(info, row: row ?? -1, dropOperation: row == nil ? .above : .on)
    }
}
