import AppKit
import DirnexCore

/// The Audio tab's list of the tags it has no row for (PLAN.md §M46 ▸ Slice 2): ISRC, BPM, a ripper's
/// checksums, lyrics. A name and a value a row, under the names a tagger shows them by. It is for a song
/// whose tags the core does not write; one it does has them in a table that edits
/// (``SoundOtherTagsEditor``).
///
/// No header, since the caption beside the table says what it is, and each cell's tooltip is the
/// whole of it: a lyric is one line here and many in the tooltip.
@MainActor
final class MediaTagTableController: NSObject {
    let entries: [MediaTagEntry]
    private let tableView = StripedTableView()

    /// The most rows the table shows before it scrolls.
    static let visibleRows = 8
    private static let rowHeight: CGFloat = 18

    init(entries: [MediaTagEntry]) {
        self.entries = entries
        super.init()
    }

    /// The table in its scroll view, `width` wide and as tall as its rows, up to ``visibleRows``.
    func makeView(width: CGFloat) -> NSView {
        let nameWidth: CGFloat = 150
        addColumn("name", width: nameWidth)
        addColumn("value", width: width - nameWidth - 24)
        tableView.headerView = nil
        // Not a stop for the keyboard: the tab's first focusable view takes the focus when the tab
        // opens, and its pane scrolls to it, which for a table under a cover and a dozen rows hid the
        // top of the cover (seen live). Its values are still selectable with the pointer.
        tableView.refusesFirstResponder = true
        tableView.rowHeight = Self.rowHeight
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnResizing = true
        tableView.dataSource = self
        tableView.delegate = self

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        let rows = CGFloat(min(entries.count, Self.visibleRows))
        let height = rows * (Self.rowHeight + tableView.intercellSpacing.height) + 2
        NSLayoutConstraint.activate([
            scrollView.widthAnchor.constraint(equalToConstant: width),
            scrollView.heightAnchor.constraint(equalToConstant: height)
        ])
        return scrollView
    }

    private func addColumn(_ identifier: String, width: CGFloat) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.width = width
        tableView.addTableColumn(column)
    }

    private static func cell(_ text: String, color: NSColor) -> NSView {
        let label = NSTextField(labelWithString: SoundDetailsText.oneLine(text))
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.isSelectable = true
        label.toolTip = text
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

// MARK: - Table

extension MediaTagTableController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(
        _ tableView: NSTableView,
        viewFor tableColumn: NSTableColumn?,
        row: Int
    ) -> NSView? {
        guard let column = tableColumn, entries.indices.contains(row) else { return nil }
        let entry = entries[row]
        return column.identifier.rawValue == "name"
            ? Self.cell(entry.name, color: .secondaryLabelColor)
            : Self.cell(entry.value, color: .labelColor)
    }

    /// Rows are for reading; a value's text can still be selected and copied.
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
}
