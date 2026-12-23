import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// How wide Brief view's columns are and what one row of it looks like (PLAN.md §M47 Slice 8). Where the
/// rows go is `BriefGeometryTests`.
@MainActor
@Suite("Brief view's columns and rows")
struct BriefMetricsTests {
    private static let bold = NSFont.boldSystemFont(ofSize: NSFont.systemFontSize)

    private static func drawn(_ name: String) -> CGFloat {
        name.size(withAttributes: [.font: bold]).width
    }

    /// Scripts whose letters stand beside each other, and names with what file names are full of.
    private nonisolated static let names = [
        "notes.txt", "Quarterly report (final) – copy 2.tar.gz", "WAVE_AVATAR_To_Ty.AV",
        "iiiiiiiiii",
        "MMMMMMMMMM", "Отчёт за квартал.docx", "Αναφορά τριμήνου.pdf", "四半期報告書.xlsx",
        "분기 보고서.hwp", "Báo cáo quý một.pdf", "דוח רבעוני.pdf", "a", "—", "100%_[draft]{1}.md"
    ]

    // MARK: - The width of a name

    @Test("the longest name has room for all of it in bold, and little more", arguments: names)
    func longest(name: String) {
        let room = FileNameRuler.marked.longest(in: ["x", name, "y"])
        let needed = Self.drawn(name)
        #expect(room >= needed)
        #expect(room <= needed * 1.04 + 5, "\(name): \(room) for \(needed)")
        #expect(room == room.rounded())
    }

    /// Letters that join or stack take less than the sum of them, so those have room to spare.
    @Test("a name in any script has room enough", arguments: [
        "التقرير الربع سنوي.pdf", "तिमाही रिपोर्ट.pdf", "รายงานไตรมาส.pdf", "👨‍👩‍👧‍👦 family 🇺🇦.jpg", "🎉🎉🎉"
    ])
    func otherScripts(name: String) {
        #expect(FileNameRuler.marked.longest(in: [name]) >= Self.drawn(name))
    }

    @Test("a Korean name stored letter by letter is as wide as the syllables drawn")
    func decomposedKorean() {
        let name = "분기 보고서 최종본.hwp"
        let ruler = FileNameRuler.marked
        let decomposed = name.decomposedStringWithCanonicalMapping
        #expect(decomposed.utf16.count > name.utf16.count)
        #expect(ruler.width(of: decomposed) == ruler.width(of: name))
    }

    /// As `FileNameDisplay` shows it, which is wider than nothing.
    @Test("a control character is as wide as the picture drawn for it")
    func controlCharacters() {
        let name = "Icon\r"
        #expect(FileNameDisplay.visible(name) != name)
        #expect(
            FileNameRuler.marked.longest(in: [name]) >= Self.drawn(FileNameDisplay.visible(name))
        )
    }

    @Test("a folder with nothing in it has no longest name")
    func noNames() {
        #expect(FileNameRuler.marked.longest(in: []) == 0)
    }

    // MARK: - The width of a column

    @Test("a column is as wide as the longest name and its icon, and never less than a short one's")
    func columnWidth() {
        for density in RowDensity.allCases {
            let metrics = BriefMetrics(density: density, longestName: 150)
            let row = metrics.row(inPaneOf: 900)
            #expect(row.height == density.rowHeight)
            #expect(row.width == 5 + density.iconSize + 5 + 150 + 4 + 26 + 5)
        }
        #expect(BriefMetrics(density: .regular, longestName: 10).row(inPaneOf: 900).width == 96)
    }

    @Test("two columns fit however long the longest name is, until the pane is too narrow for them")
    func longNames() {
        let metrics = BriefMetrics(density: .regular, longestName: 5000)
        for pane in stride(from: CGFloat(340), through: 1500, by: 7.5) {
            let width = metrics.row(inPaneOf: pane).width
            #expect(2 * (width + BriefMetrics.gap) <= pane)
            #expect(2 * (width + BriefMetrics.gap) > pane - 2)
        }
        // One column then, which is inside the pane with its gap.
        #expect(metrics.row(inPaneOf: 300).width == 160)
        #expect(metrics.row(inPaneOf: 120).width == 112)
        #expect(metrics.row(inPaneOf: 1).width == 1)
    }

    // MARK: - A row

    /// A row of its own size, laid out.
    private func row(
        _ content: FileTileContent, _ density: RowDensity = .regular, longest: [String]? = nil
    ) -> FileTileView {
        let metrics = BriefMetrics(
            density: density,
            longestName: FileNameRuler.marked.longest(in: longest ?? [content.name])
        )
        let tile = FileTileView(
            frame: NSRect(origin: .zero, size: metrics.row(inPaneOf: 2000))
        )
        tile.briefDensity = density
        tile.content = content
        tile.layoutSubtreeIfNeeded()
        return tile
    }

    /// Whether the name is drawn whole, by what AppKit answers a hover.
    private func isWhole(_ tile: FileTileView) -> Bool {
        let label = tile.nameLabel
        return label.cell?.expansionFrame(withFrame: label.bounds, in: label).isEmpty == true
    }

    @Test("the longest name is drawn whole, marked too", arguments: names)
    func theLongestIsWhole(name: String) {
        for isMarked in [false, true] {
            #expect(isWhole(row(FileTileContent(name: name, isMarked: isMarked))))
        }
    }

    @Test("a name longer than its column is cut off at the end, and floats whole under the pointer")
    func cutOff() {
        let tile = row(
            FileTileContent(name: "a name much longer than the column it is in.txt"),
            longest: ["a name much longer"]
        )
        #expect(!isWhole(tile))
        #expect(tile.nameLabel.lineBreakMode == .byTruncatingTail)
        #expect(tile.nameLabel.maximumNumberOfLines == 1)
    }

    @Test("a row is an icon with the name beside it, both in the middle of its height")
    func layout() {
        for density in RowDensity.allCases {
            let tile = row(FileTileContent(name: "notes.txt"), density)
            let icon = tile.pictureView.frame
            let name = tile.nameLabel.frame
            #expect(icon.size == NSSize(width: density.iconSize, height: density.iconSize))
            #expect(icon.minX == 5)
            #expect(abs(icon.midY - tile.bounds.midY) <= 0.5)
            #expect(name.minX == icon.maxX + 5)
            #expect(name.height == 16)
            #expect(abs(name.midY - tile.bounds.midY) <= 0.5)
            #expect(tile.nameLabel.alignment == .natural)
            // Nothing beside the name, so it has the rest of the row.
            #expect(name.maxX == tile.bounds.maxX - 5)
        }
    }

    /// The files that have one are the ones worth reading.
    @Test("the longest name is whole beside one badge of any kind, marked too")
    func oneBadge() {
        let name = "Quarterly report.txt"
        for content in [
            FileTileContent(name: name, isMarked: true, gitStatus: .modified),
            FileTileContent(name: name, isMarked: true, syncStatus: .notDownloaded),
            FileTileContent(name: name, isMarked: true, tags: [FinderTag(name: "Red", color: .red)])
        ] {
            #expect(isWhole(row(content)))
        }
    }

    @Test("the badges are at the end of the row, and the name gives them room")
    func badges() {
        let tile = row(FileTileContent(
            name: "notes.txt", tags: [FinderTag(name: "Red", color: .red)],
            syncStatus: .downloading, gitStatus: .modified
        ))
        let frames = [tile.nameLabel, tile.tagDots, tile.syncBadge, tile.gitBadge].map(\.frame)
        for (before, after) in zip(frames, frames.dropFirst()) {
            #expect(after.width > 0)
            #expect(before.maxX <= after.minX)
        }
        #expect(frames.last?.maxX == tile.bounds.maxX - 5)
        for frame in frames { #expect(abs(frame.midY - tile.bounds.midY) <= 1) }
    }

    /// The collection view keeps its tiles from one shape to the other.
    @Test("a row used again as a tile is one, and the other way about")
    func usedAgain() {
        let size = GridMetrics.tile(.standard)
        func measures(_ tile: FileTileView) -> [NSRect] {
            tile.needsLayout = true
            tile.layoutSubtreeIfNeeded()
            return [tile.pictureView.frame, tile.nameLabel.frame]
        }
        let content = FileTileContent(name: "a name on more than one line of a tile.txt")
        let fresh = FileTileView(frame: NSRect(origin: .zero, size: size))
        fresh.content = content
        let used = row(content)
        let rowSize = used.frame.size
        let asRow = measures(used)
        used.briefDensity = nil
        used.setFrameSize(size)
        #expect(measures(used) == measures(fresh))
        #expect(used.nameLabel.maximumNumberOfLines == 2)
        #expect(used.nameLabel.alignment == .center)
        #expect(used.nameLabel.cell?.wraps == true)
        used.briefDensity = .regular
        used.setFrameSize(rowSize)
        #expect(measures(used) == asRow)
        #expect(isWhole(used))
    }
}
