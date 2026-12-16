import AppKit
import DirnexCore

/// The Video tab's list of a film's tracks (PLAN.md §M46 ▸ Slice 1), one two-line row a track.
///
/// Four columns, since the tab is 548 pt wide and a column a fact would truncate all of them: the
/// track's number and kind, its language with its name under it, and its details, the codec and shape
/// on top and the depth, range, rate and flags under them (``FilmDetailsText``). Each cell's tooltip is
/// the whole of it, for a line a long name cuts short.
///
/// A Matroska film's rows can be selected (PLAN.md §M46 ▸ Slice 4): the editor under the table changes
/// the selected track, and puts what it changed back here for the row to show.
@MainActor
final class MediaTrackTableController: NSObject {
    private(set) var tracks: [MediaTrackDetails]
    let tableView = StripedTableView()
    /// Whether a row can be selected, for a film whose tracks can be changed.
    var allowsSelection = false
    /// Hears the selected row, `nil` for none.
    var onSelect: ((Int?) -> Void)?

    init(tracks: [MediaTrackDetails]) {
        self.tracks = tracks
        super.init()
    }

    /// Shows `track` in row `row`, as the editor changed it.
    func update(_ track: MediaTrackDetails, at row: Int) {
        guard tracks.indices.contains(row) else { return }
        tracks[row] = track
        tableView.reloadData(
            forRowIndexes: IndexSet(integer: row),
            columnIndexes: IndexSet(integersIn: 0..<tableView.numberOfColumns)
        )
    }

    /// The table in its scroll view, `width` wide and `height` tall.
    func makeView(width: CGFloat, height: CGFloat) -> NSView {
        addColumn("position", title: "#", width: 24)
        addColumn(
            "kind",
            title: String(
                localized: "Kind",
                comment: "Get Info's Video tab: column header, a track's kind."
            ),
            width: 64
        )
        addColumn(
            "language",
            title: String(
                localized: "Language",
                comment: "Get Info's Video tab: column header, a track's language and name."
            ),
            width: 110
        )
        addColumn(
            "details",
            title: String(
                localized: "Details",
                comment: "Get Info's Video tab: column header, a track's codec, shape, rate and flags."
            ),
            width: width - 24 - 64 - 110 - 30
        )
        tableView.rowHeight = 34
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsColumnResizing = true
        tableView.dataSource = self
        tableView.delegate = self

        let scrollView = NSScrollView()
        scrollView.documentView = tableView
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            scrollView.widthAnchor.constraint(equalToConstant: width),
            scrollView.heightAnchor.constraint(equalToConstant: height)
        ])
        return scrollView
    }

    private func addColumn(_ identifier: String, title: String, width: CGFloat) {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
        column.title = title
        column.width = width
        tableView.addTableColumn(column)
    }

    /// A cell of one line, or of two with the second in the secondary colour.
    private static func cell(_ first: String, _ second: String?) -> NSView {
        let top = label(first, color: .labelColor)
        var views: [NSView] = [top]
        if let second, !second.isEmpty { views.append(label(second, color: .secondaryLabelColor)) }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        let cell = TrackCellView()
        cell.lines = views.compactMap { $0 as? NSTextField }
        cell.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        cell.toolTip = [first, second].compactMap(\.self).filter { !$0.isEmpty }.joined(
            separator: "\n"
        )
        return cell
    }

    private static func label(_ text: String, color: NSColor) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = color
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
}

// MARK: - Table

extension MediaTrackTableController: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int { tracks.count }

    func tableView(
        _ tableView: NSTableView,
        viewFor tableColumn: NSTableColumn?,
        row: Int
    ) -> NSView? {
        guard let column = tableColumn, tracks.indices.contains(row) else { return nil }
        let track = tracks[row]
        return switch column.identifier.rawValue {
        case "position": Self.cell(String(track.position), nil)
        case "kind": Self.cell(FilmDetailsText.kind(track.kind), nil)
        case "language": Self.cell(FilmDetailsText.language(track), track.name)
        default: Self.cell(FilmDetailsText.summary(track), FilmDetailsText.particulars(track))
        }
    }

    /// Rows are for reading, unless the editor below changes the selected one.
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { allowsSelection }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = tableView.selectedRow
        onSelect?(row >= 0 ? row : nil)
    }
}

/// A cell whose lines turn to the selection's text colour on a selected row, as a table cell's own text
/// field does: the secondary line in its usual grey would be hard to read on the accent colour.
private final class TrackCellView: NSTableCellView {
    var lines: [NSTextField] = []

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let emphasized = backgroundStyle == .emphasized
            for (index, line) in lines.enumerated() {
                line.textColor = emphasized
                    ? .alternateSelectedControlTextColor.withAlphaComponent(index == 0 ? 1 : 0.75)
                    : index == 0 ? .labelColor : .secondaryLabelColor
            }
        }
    }
}
