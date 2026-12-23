import AppKit

extension NSImageView {
    /// Let a drag over this view reach the one it is drawn on.
    ///
    /// An image view signs up for drags by itself, editable or not, for files and pictures among others, and
    /// AppKit gives a drag to the deepest view that signed up for what it carries, whatever `hitTest` says.
    /// So a drop on a folder's icon was lost where one on its name went into the folder (seen 2026-12-23,
    /// in the list as well as the grid).
    func leaveDropsToTheViewBelow() {
        unregisterDraggedTypes()
    }
}
