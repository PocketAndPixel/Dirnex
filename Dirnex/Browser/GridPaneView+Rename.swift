import AppKit
import DirnexCore

/// The name open for typing over one tile.
struct GridNameEditing {
    let row: Int
    let field: GridNameField
}

/// F2 in the grid (PLAN.md §M47 Slice 5). The pane runs the rename, as in the list
/// (`PanelViewController+Rename`), and the grid puts a field over the tile's name.
///
/// **The field is the grid's own and not the tile's.** A collection view takes a tile away as soon as it
/// is scrolled off screen, and a field in it would end there, with half a name given to the file, where
/// the list keeps the row being renamed (both probed 2026-12-23). Over the tiles it can also grow past
/// its own as a long name is typed.
extension GridPaneView {
    /// Open the field over `row`, if that is the one the pane is renaming. An edit that ends closes it
    /// itself (`onEnd`): the pane asks for the row again in the middle of that, with AppKit still inside
    /// a call to the field.
    func updateNameField(forRow row: Int) {
        let pane = dataSource as? any GridPaneDataSource
        guard let edit = pane?.nameBeingEdited(atRow: row) else { return }
        guard nameEditing?.row != row else { return }
        closeNameField()
        let field = GridNameField(name: edit.name, delegate: edit.delegate)
        field.onChange = { [weak self] in self?.nameChanged() }
        field.onEnd = { [weak self] in self?.closeNameField() }
        nameEditing = GridNameEditing(row: row, field: field)
        addSubview(field)
        placeNameField()
    }

    /// Take the field away. The name typed has been handed to the pane by then, or is now, as when the
    /// list is reloaded, and the keyboard goes back to the grid with it.
    func closeNameField() {
        guard let field = nameEditing?.field else { return }
        if field.currentEditor() != nil {
            // Ends the edit, which comes back here.
            window?.makeFirstResponder(self)
            guard nameEditing?.field === field else { return }
        }
        nameEditing = nil
        field.onChange = nil
        field.onEnd = nil
        field.delegate = nil
        field.removeFromSuperview()
        // AppKit may still be inside a call to it, and nothing else holds it now.
        _ = Unmanaged.passRetained(field).autorelease()
    }

    /// Put the field over its tile's name: a little wider, and as tall as what is typed, so one row for a
    /// short name (Oleg, 2026-12-23), but not past the end of the grid.
    func placeNameField() {
        guard let nameEditing else { return }
        let tile = geometry.frame(ofRow: nameEditing.row)
        let width = tile.width - 2
        let top = tile.minY + GridMetrics.nameTop(inTileOfHeight: tile.height) - GridNameField.inset
        // A grid not laid out since a reload can still end above the tile.
        let most = max(bounds.maxY - top, GridMetrics.nameHeight)
        let height = min(nameEditing.field.height(forWidth: width), most)
        nameEditing.field.frame = NSRect(x: tile.minX + 1, y: top, width: width, height: height)
    }

    /// More was typed: a taller field may have grown off the bottom of the pane.
    private func nameChanged() {
        placeNameField()
        if let frame = nameEditing?.field.frame { scrollToVisible(frame) }
    }
}

/// The field a tile's name is typed in, on as many lines as it takes.
final class GridNameField: NSTextField {
    /// Between the field's edge and its text, above and below.
    static let inset: CGFloat = 3

    var onChange: (() -> Void)?
    var onEnd: (() -> Void)?

    init(name: String, delegate: any NSTextFieldDelegate) {
        super.init(frame: .zero)
        stringValue = name
        self.delegate = delegate
        font = .systemFont(ofSize: NSFont.systemFontSize)
        alignment = .center
        isEditable = true
        isSelectable = true
        isBordered = true
        bezelStyle = .squareBezel
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        textColor = .labelColor
        cell?.wraps = true
        cell?.isScrollable = false
        lineBreakMode = .byWordWrapping
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// How tall it has to be for all of what is typed, `width` wide.
    func height(forWidth width: CGFloat) -> CGFloat {
        let whole = NSTextFieldCell(textCell: stringValue)
        whole.font = font
        whole.alignment = alignment
        whole.wraps = true
        whole.isBordered = true
        whole.bezelStyle = .squareBezel
        let bounds = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return whole.cellSize(forBounds: bounds).height + 2
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        onChange?()
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        onEnd?()
    }
}
