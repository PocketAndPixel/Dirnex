import AppKit
import DirnexCore

/// The Video tab's list of a film's tracks (PLAN.md §M46 ▸ Slice 1), one two-line row a track.
///
/// Four columns, since the tab is 548 pt wide and a column a fact would truncate all of them: the
/// track's number and kind, its language with its name under it, and its details, the codec and shape
/// on top and the depth, range, rate and flags under them (``FilmDetailsText``). Each cell's tooltip is
/// the whole of it, for a line a long name cuts short.
@MainActor
final class MediaTrackTableController: NSObject {
    let tracks: [MediaTrackDetails]
    private let tableView = StripedTableView()

    init(tracks: [MediaTrackDetails]) {
        self.tracks = tracks
        super.init()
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
        stack.toolTip = [first, second].compactMap(\.self).filter { !$0.isEmpty }.joined(
            separator: "\n"
        )
        return stack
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

    /// Rows are for reading, and a selection would only hide the secondary line's colour.
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }
}
