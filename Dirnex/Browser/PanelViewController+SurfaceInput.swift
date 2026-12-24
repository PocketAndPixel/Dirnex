import AppKit
import DirnexCore
import Quartz

/// The pane's `PaneSurface` input callbacks — every key/gesture the view drawing its rows forwards
/// (open, go-up, backspace, type-to-filter, mark, invert, Quick Look, edit-path, focus).
/// Split out of `PanelViewController` proper to keep that file under the length limit; the
/// two rendering helpers these callbacks lean on (`redrawRow`, `setFilter`) live here too,
/// since nothing else uses them.
extension PanelViewController: PaneSurfaceInput {
    func paneSurfaceOpenSelection(_ surface: any PaneSurface) {
        if cursorOnParentRow {
            goToParent()
        } else {
            openCurrentEntry()
        }
    }

    /// Cmd+Return. On `..` it goes up, as Return does: there is nothing to open in another pane.
    func paneSurfaceOpenSelectionInOtherPane(_ surface: any PaneSurface) {
        if cursorOnParentRow {
            goToParent()
        } else {
            openCurrentEntry(inOtherPane: true)
        }
    }

    func paneSurfaceGoToParent(_ surface: any PaneSurface) {
        goToParent()
    }

    func paneSurface(_ surface: any PaneSurface, menuForRow row: Int) -> NSMenu? {
        contextMenu(forRow: row)
    }

    /// Hovering changes nothing but the tree's active indent guide — never the cursor, never the
    /// marks. A pane where the pointer resting somewhere moved the target of F5 would be a
    /// different application.
    func paneSurface(_ surface: any PaneSurface, didHoverRow row: Int) {
        updateTreeGuides()
    }

    func paneSurfaceBackspace(_ surface: any PaneSurface) {
        if panel.model.filter.isEmpty {
            goToParent()
        } else {
            setFilter(String(panel.model.filter.dropLast()))
        }
    }

    func paneSurfaceCancel(_ surface: any PaneSurface) {
        if !panel.model.filter.isEmpty {
            setFilter("")
        } else if host?.isQuickViewEnabled == true {
            // Esc backs out of Quick View before touching the marks — it's a distinct mode the
            // user stepped into, and the preview is the obvious thing to dismiss. It closes
            // straight out to the file list from any of the three sizes rather than stepping down
            // to a smaller one, which would make Esc a mode changer instead of an exit.
            host?.closeQuickView()
        } else if panel.selectionCount > 0 {
            let previousMarks = panel.selection
            panel.clearSelection()
            recordMarkChange(since: previousMarks, label: .clearSelection)
            resetMouseSelectionAnchor()
            redrawAfterSelectionChange()
        }
    }

    func paneSurface(_ surface: any PaneSurface, didType text: String) {
        setFilter(panel.model.filter + text)
    }

    func paneSurfaceToggleMarkAndAdvance(_ surface: any PaneSurface) {
        guard !panel.isEmpty else { return }
        // Space on `..` marks nothing (it isn't a real entry) — just step onto the
        // first entry, matching the "advance" half of the gesture.
        if cursorOnParentRow {
            surface.placeCursor(onRow: parentRowCount)
            surface.scrollRowToVisible(parentRowCount)
            return
        }
        // Capture the entry under the cursor before we advance past it: Space on a
        // directory also computes its size in place (TC), applied when the walk lands.
        let sizedDirectory = panel.currentEntry.flatMap { $0.isDirectoryLike ? $0 : nil }
        let markedRow = row(forEntryIndex: panel.cursor)
        let previousMarks = panel.selection
        panel.toggleMarkAtCursorAndAdvance()
        recordMarkChange(since: previousMarks, label: .mark)
        redrawRow(markedRow)
        syncCursorToTable()
        updateChrome()
        refreshQuickLookIfVisible()
        if let sizedDirectory {
            computeDirectorySize(for: sizedDirectory)
        }
    }

    func paneSurfaceSwitchPanel(_ surface: any PaneSurface) {
        host?.panelRequestsFocusSwitch(self)
    }

    func paneSurfaceMarkAll(_ surface: any PaneSurface) {
        let previousMarks = panel.selection
        panel.selectAll()
        recordMarkChange(since: previousMarks, label: .selectAll)
        redrawAfterSelectionChange()
    }

    func paneSurfaceInvertMarks(_ surface: any PaneSurface) {
        invertMarks()
    }

    func paneSurfaceToggleQuickLook(_ surface: any PaneSurface) {
        guard let previewPanel = QLPreviewPanel.shared() else { return }
        if QLPreviewPanel.sharedPreviewPanelExists(), previewPanel.isVisible {
            previewPanel.orderOut(nil)
        } else {
            previewPanel.makeKeyAndOrderFront(nil)
            // Opening on an archive member: it has no on-disk file yet, so extract it on demand
            // and reload the panel once it lands. A no-op for a local file or empty selection.
            // The *open* spelling, because this is the key the user pressed — an encrypted archive
            // asks for its passphrase here rather than showing nothing (PLAN.md §M19).
            openArchivePreview { [weak self] in self?.refreshQuickLookIfVisible() }
            // The same, one kind of elsewhere further out (PLAN.md §M21 Slice 10) — and this is the
            // key that resolves a Quick View placeholder, so the landing fetch re-drives that
            // surface too rather than leaving the card up until the cursor next moves.
            let redrawPreviews: @MainActor () -> Void = { [weak self] in
                guard let self else { return }
                refreshQuickLookIfVisible()
                // The bytes the Quick View placeholder was standing in for have arrived — or have
                // started arriving — so the surface showing that card has to be re-driven. This is
                // the same funnel a cursor step uses (`updateChrome`), which is where "re-deliver
                // the preview for this pane" already lives.
                host?.panelCursorDidChange(self)
            }
            openRemotePreview(onStarted: redrawPreviews, onReady: redrawPreviews)
        }
    }

    func paneSurfaceMinimumCursorRow(_ surface: any PaneSurface) -> Int {
        host?.quickViewMode.isFullSize == true ? parentRowCount : 0
    }

    func paneSurface(_ surface: any PaneSurface, stepQuickViewCursorBy delta: Int) -> Bool {
        guard host?.quickViewMode.isFullSize == true else { return false }
        // Through the window, not `stepCursor` directly: the preview it owns turns the page for the
        // step, so the keys flip like the gesture instead of swapping the file in place.
        // Consumed either way — a ← on the first file is the end of the list, not an arrow key the
        // surface should get a second go at.
        host?.flipQuickView(steps: delta)
        return true
    }

    func paneSurface(_ surface: any PaneSurface, scrollQuickView move: QuickViewScroll) -> Bool {
        host?.scrollQuickView(move) == true
    }

    func paneSurfaceEditPath(_ surface: any PaneSurface) {
        // Editing a virtual results path as text makes no sense — base the field at Home so a
        // typed path navigates out of the results into a real directory. Same rule the bar's own
        // double-click uses, so the two ways in agree (iCloud Drive bases at its real container).
        let base = PathBarView.editBase(for: panel.path) ?? VFSPath.local(NSHomeDirectory())
        pathBar.beginEditing(base: base)
    }

    /// The user moved the cursor, by an arrow or a click. The pane placing it itself is reported here
    /// too and changes nothing: the model is where that cursor came from.
    func paneSurfaceCursorDidMove(_ surface: any PaneSurface) {
        guard !isSyncingSelection else { return }
        guard reconcileCursorFromTable() else { return }
        updateChrome()
        refreshQuickLookIfVisible()
    }

    /// Double-click: go up on the `..` row, otherwise open the clicked entry.
    func paneSurface(_ surface: any PaneSurface, didDoubleClickRow row: Int) {
        guard row >= 0 else { return }
        if isParentRow(row) {
            goToParent()
            return
        }
        guard let index = entryIndex(forRow: row) else { return }
        panel.moveCursor(to: index)
        openCurrentEntry()
    }

    func paneSurfaceDidBecomeFirstResponder(_ surface: any PaneSurface) {
        host?.panelDidBecomeActive(self)
    }
}

// MARK: - Rendering helpers

extension PanelViewController {
    /// Repaint one row in place. Internal rather than file-private because `+Sizing` repaints a
    /// single row when a server-side size walk starts, lands or gives up — Swift's `private` does
    /// not cross files (docs/NOTES.md ▸ file splitting), and a second copy of two lines is how the
    /// two would drift.
    func redrawRow(_ row: Int) {
        surface.reloadRow(row)
    }
}

private extension PanelViewController {
    /// Replace the type-to-filter and re-render. `Panel`/`DirectoryModel` re-anchor the
    /// cursor by identity across the change, so the cursor stays on the same file when
    /// it survives the narrowing.
    func setFilter(_ text: String) {
        panel.setFilter(text)
        reloadEverything()
        refreshQuickLookIfVisible()
    }
}
