import AppKit
import DirnexCore

/// The Audio tab's "Other tags:" as a table that edits (PLAN.md §M46 ▸ Slice 14): the tags of a FLAC, MP3
/// or M4A song that have no row of their own, each a name and a value typed in place, with + and − under
/// the table. A song whose tags the core does not write keeps the read-only ``MediaTagTableController``.
///
/// It edits the core's own model (``SoundOtherTags``), which says which names the song takes; the tab's one
/// Save writes it with the rest (``AttributesController+SoundSave``). A value emptied takes its tag away,
/// as an emptied field of the tab does.
///
/// **A value of more than one line is edited in a box under the table**, shown while its row is selected:
/// lyrics, mostly. A cell is one line, and ending an edit there would leave the breaks to chance. A break
/// pasted or typed (⌥Return) into a cell moves the edit to the box, caret and all.
///
/// **The keyboard**: Space edits the selected tag's value and Delete takes the selected tags away. Tab goes
/// from a name to its value and on to the next tag, and from the last one to +. Return ends the edit of a
/// cell and leaves the sheet up, and Escape ends it with the cell as it was; on the table the two are
/// Save's and Cancel's, as everywhere in the sheet.
@MainActor
final class SoundOtherTagsEditor: NSObject {
    enum Column: String, CaseIterable {
        case name, value
    }

    /// The tags as the table now has them.
    private(set) var tags: SoundOtherTags
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?

    let tableView = OtherTagsTableView()
    let addButton: NSButton
    let removeButton: NSButton
    /// The text of the selected tag, where it has more than one line.
    let linesView = CaptionTextView()
    let note = NSTextField(wrappingLabelWithString: "")
    private(set) lazy var linesField = MultiLineField(linesView)
    /// The row whose value the box holds, while it shows.
    private(set) var linesRow: Int?
    /// The tag a cell's edit started from, which Escape puts back.
    private var tagBeforeEdit: SoundOtherTags.Row?

    /// The fewest and the most rows the table has room for; past the most it scrolls. One more than the
    /// song has tags, so a tag added to a short list lands in sight, and the height stays as it opened, so
    /// + does not move from under the pointer.
    private static let visibleRows = 3...8
    private static let rowHeight: CGFloat = 20
    private static let nameWidth: CGFloat = 150
    private static let linesHeight: CGFloat = 110
    private static let noteGap: CGFloat = 10

    init(_ tags: SoundOtherTags) {
        self.tags = tags
        addButton = AttributeRow.glyphButton("plus", label: String(
            localized: "Add a tag",
            comment: "Get Info's Audio tab: tooltip and VoiceOver's name for the + button under the other tags."
        ))
        removeButton = AttributeRow.glyphButton("minus", label: String(
            localized: "Remove the selected tags",
            comment: "Get Info's Audio tab: tooltip and VoiceOver's name for the − button under the other tags."
        ))
        super.init()
        addButton.target = self
        addButton.action = #selector(addTag(_:))
        removeButton.target = self
        removeButton.action = #selector(removeTags(_:))
    }

    var hasChanges: Bool { tags.hasChanges }
    var isValid: Bool { tags.isValid }

    // MARK: - View

    /// The table, its buttons with the note beside them, and the box, `width` wide. The note is beside the
    /// buttons rather than under them, where the pane's fold would hide why Save went off.
    func makeView(width: CGFloat) -> NSView {
        let buttons = NSStackView(views: [addButton, removeButton, note])
        buttons.orientation = .horizontal
        buttons.spacing = 6
        buttons.setCustomSpacing(Self.noteGap, after: removeButton)

        linesView.isRichText = false
        linesView.allowsUndo = true
        linesView.font = .systemFont(ofSize: NSFont.systemFontSize)
        linesView.setAccessibilityLabel(Self.label(.value))
        linesView.onChange = { [weak self] in self?.linesChanged() }
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .systemOrange
        note.isSelectable = false

        let stack = NSStackView(views: [makeTable(width: width), buttons, linesField])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        NSLayoutConstraint.activate([
            linesField.widthAnchor.constraint(equalToConstant: width),
            linesField.heightAnchor.constraint(equalToConstant: Self.linesHeight),
            note.widthAnchor.constraint(
                equalToConstant: width - 2 * AttributeRow.glyphButtonWidth - buttons.spacing - Self.noteGap
            )
        ])
        refreshControls()
        return stack
    }

    private func makeTable(width: CGFloat) -> NSView {
        for column in Column.allCases {
            let tableColumn = NSTableColumn(identifier: .init(column.rawValue))
            tableColumn.width = column == .name ? Self.nameWidth : width - Self.nameWidth - 24
            tableView.addTableColumn(tableColumn)
        }
        tableView.headerView = nil
        tableView.rowHeight = Self.rowHeight
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnResizing = true
        tableView.allowsMultipleSelection = true
        tableView.allowsTypeSelect = false
        tableView.dataSource = self
        tableView.delegate = self
        tableView.target = self
        tableView.doubleAction = #selector(doubleClicked(_:))
        tableView.onDelete = { [weak self] in self?.removeTags(nil) }
        tableView.onEdit = { [weak self] in self?.editSelected() }

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let rows = min(
            max(tags.rows.count + 1, Self.visibleRows.lowerBound),
            Self.visibleRows.upperBound
        )
        let height = CGFloat(rows) * (Self.rowHeight + tableView.intercellSpacing.height) + 2
        NSLayoutConstraint.activate([
            scrollView.widthAnchor.constraint(equalToConstant: width),
            scrollView.heightAnchor.constraint(equalToConstant: height)
        ])
        return scrollView
    }

    /// VoiceOver's name for a column's cells, and the grey word in an empty one.
    private static func label(_ column: Column) -> String {
        switch column {
        case .name: String(localized: "Name", comment: "File-list column header: the entry's name.")
        case .value:
            String(
                localized: "Value",
                comment: "Quick View tree column header, and the strip's name for the selected value's text"
            )
        }
    }

    // MARK: - Adding and removing

    @objc func addTag(_: Any?) {
        endCellEdit()
        let row = tags.addRow()
        tableView.reloadData()
        edit(.name, at: row)
        changed()
    }

    /// Takes the selected tags out of the list and selects the one after them, so − goes on from there.
    @objc func removeTags(_: Any?) {
        endCellEdit()
        let selected = tableView.selectedRowIndexes.filter(tags.rows.indices.contains)
        guard let first = selected.first else { return }
        for row in selected.reversed() { tags.removeRow(at: row) }
        linesRow = nil
        tableView.reloadData()
        let next = min(first, tags.rows.count - 1)
        tableView.selectRowIndexes(next < 0 ? [] : [next], byExtendingSelection: false)
        changed()
    }

    /// Hands over what the cell being typed in holds, before the rows move under it.
    private func endCellEdit() {
        guard let window = tableView.window, let editor = window.firstResponder as? NSTextView,
              editor.isFieldEditor, (editor.delegate as? NSView)?.isDescendant(of: tableView) == true
        else { return }
        window.makeFirstResponder(tableView)
    }

    // MARK: - Editing

    /// Starts the edit of one cell, or of the box for a value with more than one line.
    func edit(_ column: Column, at row: Int) {
        guard tags.rows.indices.contains(row) else { return }
        tableView.selectRowIndexes([row], byExtendingSelection: false)
        tableView.scrollRowToVisible(row)
        refreshControls()
        if column == .value, linesRow == row {
            focusLines()
        } else {
            tableView.editColumn(Self.index(column), row: row, with: nil, select: true)
        }
    }

    /// The box may have only just appeared, and the pane scrolls to where the focused view is
    /// (``FocusFollowingScrollView``), so it has to be laid out first.
    private func focusLines() {
        tableView.window?.layoutIfNeeded()
        tableView.window?.makeFirstResponder(linesView)
    }

    private static func index(_ column: Column) -> Int {
        column == .name ? 0 : 1
    }

    private func editSelected() {
        let row = tableView.selectedRow
        guard tags.rows.indices.contains(row) else { return }
        edit(tags.rows[row].name.isEmpty ? .name : .value, at: row)
    }

    @objc private func doubleClicked(_: Any?) {
        guard let column = Column.allCases.first(
            where: { Self.index($0) == tableView.clickedColumn }
        )
        else { return }
        edit(column, at: tableView.clickedRow)
    }

    private func changed() {
        refreshControls()
        onChange?()
    }

    private func linesChanged() {
        guard let row = linesRow else { return }
        tags.setValue(linesView.string, at: row)
        tableView.reloadData(forRowIndexes: [row], columnIndexes: [Self.index(.value)])
        showProblem()
        onChange?()
    }

    /// − , the box and the note, as the selection and the tags now are.
    private func refreshControls() {
        let selected = tableView.selectedRowIndexes.filter(tags.rows.indices.contains)
        removeButton.isEnabled = !selected.isEmpty
        let row = selected.count == 1 ? selected.first : nil
        // A value typed down to one line stays in the box until its row is left.
        if row == nil || row != linesRow {
            linesRow = row.flatMap { Self.hasLines(tags.rows[$0].value) ? $0 : nil }
        }
        linesField.isHidden = linesRow == nil
        if let linesRow, linesView.string != tags.rows[linesRow].value {
            linesView.string = tags.rows[linesRow].value
        }
        showProblem()
    }

    private static func hasLines(_ value: String) -> Bool {
        value.contains(where: \.isNewline)
    }

    // MARK: - Problems

    /// What stops the save, the selected tag's problem before another's.
    private func showProblem() {
        let rows = [tableView.selectedRow] + Array(tags.rows.indices)
        let found = rows.lazy.compactMap { row in self.tags.problem(at: row).map { (row, $0) } }.first
        note.stringValue = found.map { Self.sentence(
            $1,
            name: tags.canonicalName(tags.rows[$0].name)
        ) } ?? ""
        note.isHidden = found == nil
    }

    /// Why a tag called `name` cannot be saved as it stands.
    static func sentence(_ problem: SoundOtherTags.Problem, name: String) -> String {
        switch problem {
        case .noName:
            String(
                localized: "A tag needs a name.",
                comment: "Get Info's Audio tab, under the other tags: a tag added with a value and no name."
            )
        case .nameHasField:
            String(
                localized: "“\(name)” has a row of its own in this tab.",
                comment: """
                Get Info's Audio tab, under the other tags: a tag named as one the tab shows apart (TITLE, \
                YEAR), so it can't be added to the list. %@ is the tag's name.
                """
            )
        case .nameTaken:
            String(
                localized: "There is already a tag called “\(name)”.",
                comment: "Get Info's Audio tab, under the other tags: a second tag of the same name. %@ is the name."
            )
        case .nameNotAllowed:
            String(
                localized: "A FLAC tag’s name takes only English letters, digits and punctuation, and no “=”.",
                comment: "Get Info's Audio tab, under the other tags: a name the file format cannot hold."
            )
        }
    }
}

// MARK: - Table

extension SoundOtherTagsEditor: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in _: NSTableView) -> Int { tags.rows.count }

    func tableViewSelectionDidChange(_: Notification) { refreshControls() }

    func tableView(_: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let column = tableColumn.flatMap({ Column(rawValue: $0.identifier.rawValue) }),
              tags.rows.indices.contains(row)
        else { return nil }
        let tag = tags.rows[row]
        let text = column == .name ? tag.name : tag.value
        let field = NSTextField()
        field.keepToOneLine()
        // Single-line mode would drop the breaks of a pasted value before anyone saw them.
        if column == .value { field.usesSingleLineMode = false }
        let hasLines = column == .value && Self.hasLines(text)
        field.stringValue = hasLines ? SoundDetailsText.oneLine(text) : text
        field.isEditable = !hasLines
        field.isBordered = false
        field.drawsBackground = false
        field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        field.textColor = column == .name ? .secondaryLabelColor : .labelColor
        field.placeholderString = Self.label(column)
        field.setAccessibilityLabel(Self.label(column))
        field.toolTip = text.isEmpty ? nil : text
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false

        let cell = NSTableCellView()
        cell.addSubview(field)
        cell.textField = field
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            field.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}

// MARK: - Cells

extension SoundOtherTagsEditor: NSTextFieldDelegate {
    /// Where in the table a cell's field is.
    private func place(of field: NSView) -> (column: Column, row: Int)? {
        let row = tableView.row(for: field)
        let index = tableView.column(for: field)
        guard tags.rows.indices.contains(row),
              let column = Column.allCases.first(where: { Self.index($0) == index })
        else { return nil }
        return (column, row)
    }

    /// Comes with the first change, before it is in the tags.
    func controlTextDidBeginEditing(_ notification: Notification) {
        tagBeforeEdit = (notification.object as? NSTextField).flatMap(place(of:)).map { tags.rows[
            $0.row
        ] }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let (column, row) = place(of: field)
        else { return }
        let text = field.stringValue
        switch column {
        case .name:
            tags.setName(text, at: row)
        case .value:
            tags.setValue(text, at: row)
            if Self.hasLines(text) { moveToLines(from: field, row: row) }
        }
        showProblem()
        onChange?()
    }

    /// Goes on in the box with a value that has just got its first line break.
    private func moveToLines(from field: NSTextField, row: Int) {
        let caret = field.currentEditor()?.selectedRange.location
        linesRow = nil
        refreshControls()
        guard linesRow == row else { return }
        focusLines()
        tableView.reloadData(forRowIndexes: [row], columnIndexes: [Self.index(.value)])
        if let caret {
            linesView.setSelectedRange(NSRange(location: caret, length: 0))
            linesView.scrollRangeToVisible(linesView.selectedRange())
        }
    }

    /// A name typed shows as the file will list it: `bpm` as `BPM`. One left as read keeps its spelling.
    func controlTextDidEndEditing(_ notification: Notification) {
        tagBeforeEdit = nil
        guard let field = notification.object as? NSTextField,
              let (column, row) = place(of: field), column == .name
        else { return }
        let tag = tags.rows[row]
        let name = tags.canonicalName(tag.name)
        guard name != tag.name, tag.origin.map({ tags.original[$0].name }) != tag.name else { return }
        tags.setName(name, at: row)
        field.stringValue = name
        showProblem()
        onChange?()
    }

    /// Takes back what was typed into a cell since its edit began.
    private func revert(_ column: Column, at row: Int) {
        guard let before = tagBeforeEdit else { return }
        switch column {
        case .name: tags.setName(before.name, at: row)
        case .value: tags.setValue(before.value, at: row)
        }
        let cell = tableView.view(atColumn: Self.index(column), row: row, makeIfNecessary: false)
        (cell as? NSTableCellView)?.textField?.currentEditor()?.string = column == .name
            ? before.name : before.value
        showProblem()
        onChange?()
    }

    func control(_ control: NSControl, textView _: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let (column, row) = place(of: control) else { return false }
        switch (selector, column) {
        case (#selector(NSResponder.insertTab(_:)), .name):
            edit(.value, at: row)
        case (#selector(NSResponder.insertTab(_:)), .value):
            if row + 1 < tags.rows.count {
                edit(.name, at: row + 1)
            } else {
                tableView.window?.makeFirstResponder(addButton)
            }
        case (#selector(NSResponder.insertBacktab(_:)), .value):
            edit(.name, at: row)
        case (#selector(NSResponder.insertBacktab(_:)), .name):
            if row > 0 {
                edit(.value, at: row - 1)
            } else {
                tableView.window?.makeFirstResponder(tableView)
            }
        case (#selector(NSResponder.insertNewline(_:)), _):
            // Taken here, or the field ends its edit and passes the key on to the sheet's Save.
            tableView.window?.makeFirstResponder(tableView)
        case (#selector(NSResponder.cancelOperation(_:)), _):
            revert(column, at: row)
            tableView.window?.makeFirstResponder(tableView)
        default:
            return false
        }
        return true
    }
}

/// The other tags' table: Delete takes the selected tags away, and Space edits one.
final class OtherTagsTableView: StripedTableView {
    var onDelete: (() -> Void)?
    var onEdit: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard modifiers.isEmpty, selectedRow >= 0 else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 51, 117: onDelete?() // Delete, Forward Delete
        case 49: onEdit?() // Space
        case 36, 76: nextResponder?.keyDown(with: event) // Return, Enter: the table would edit a name
        default: super.keyDown(with: event)
        }
    }

    /// The table sees to ``pressTarget(_:)`` itself but for its first click: with the focus elsewhere it
    /// handed that one to the cell unasked (`validateProposedFirstResponder` never ran), and the edit began
    /// with no row selected. Seen with real clicks on macOS 26.6.2; a test's table does not do it.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return NSApp.currentEvent?.type == .leftMouseDown ? hit.map(pressTarget) : hit
    }

    /// Where a press on `view` goes: to the table for a tag that is not selected, so it selects it first and
    /// − and Delete always have the tag being edited to work on.
    func pressTarget(_ view: NSView) -> NSView {
        let row = row(for: view)
        return row < 0 || selectedRowIndexes.contains(row) ? view : self
    }

    /// Tab into the table lands on a tag, so the keys above have one to work on. A click picks its own.
    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became, selectedRow < 0, numberOfRows > 0, NSApp.currentEvent?.type != .leftMouseDown {
            selectRowIndexes([0], byExtendingSelection: false)
        }
        return became
    }
}
