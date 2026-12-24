import AppKit
import DirnexCore
import Testing

@testable import Dirnex

/// Get Info's rows stay clear of a scroll bar that takes room (System Settings ▸ Appearance ▸ Show scroll
/// bars ▸ Always, or a mouse with no trackpad), and stand where they always have under one that floats.
///
/// The tabs' rows have a fixed width, and with such a bar it was wider than what was left to see: fields,
/// tables and separators ran under the bar. The style is set on each pane, as AppKit sets it when the
/// setting changes, so both are tested whatever this Mac shows.
@Suite("Get Info ▸ rows beside a scroll bar")
@MainActor
struct AttributesScrollBarLayoutTests {
    /// A pane as laid out: how much of its width can be seen, where its controls stand in it, and how far
    /// the last column of each table in it reaches past what the table shows.
    private struct Measured {
        let label: String
        let pane: CGFloat
        let visible: CGFloat
        let controls: [NSRect]
        let overhangs: [CGFloat]

        var left: CGFloat { controls.map(\.minX).min() ?? 0 }
        var top: CGFloat { controls.map(\.minY).min() ?? 0 }
        var right: CGFloat { controls.map(\.maxX).max() ?? 0 }
    }

    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    /// What the stacks under `view` place, without the views those are made of.
    private func controls(_ view: NSView) -> [NSView] {
        guard let stack = view as? NSStackView else { return view.isHidden ? [] : [view] }
        return stack.isHidden ? [] : stack.arrangedSubviews.flatMap(controls)
    }

    /// Every tab with a pane, or the one pane of a panel without tabs, laid out under `style`.
    private func measure(_ panel: NSView, _ style: NSScroller.Style) throws -> [Measured] {
        let tabs = all(panel).lazy.compactMap { $0 as? NSTabView }.first
        var measured: [Measured] = []
        for index in 0..<(tabs?.numberOfTabViewItems ?? 1) {
            tabs?.selectTabViewItem(at: index)
            let root = try #require(tabs.map { $0.tabViewItem(at: index).view } ?? panel)
            // A tab with extended attributes is a table alone, with no pane around it.
            guard let pane = all(root).lazy.compactMap({ $0 as? FocusFollowingScrollView }).first else {
                continue
            }
            for scrollView in all(pane).compactMap({ $0 as? NSScrollView }) {
                scrollView.scrollerStyle = style
            }
            panel.setFrameSize(panel.fittingSize)
            panel.layoutSubtreeIfNeeded()
            let document = try #require(pane.documentView)
            let placed = document.subviews.flatMap(controls)
            measured.append(Measured(
                label: tabs?.tabViewItem(at: index).label ?? "remote",
                pane: pane.frame.width,
                visible: pane.contentView.bounds.width,
                // By alignment rects, since a label's frame reaches 2 pt past its text on each side.
                controls: placed.map {
                    $0.convert($0.alignmentRect(forFrame: $0.bounds), to: pane.contentView)
                },
                overhangs: all(document).compactMap { $0 as? NSTableView }.map { table in
                    table.frameOfCell(atColumn: table.numberOfColumns - 1, row: 0).maxX
                        - (table.enclosingScrollView?.contentView.bounds.width ?? 0)
                }
            ))
        }
        return measured
    }

    /// Nothing under the bar, the rows as wide as without it, and all of it back when the bar floats.
    private func expectClear(_ panel: NSView, tabs count: Int) throws {
        let floating = try measure(panel, .overlay)
        let beside = try measure(panel, .legacy)
        #expect(floating.count == count && beside.count == count)
        for (before, after) in zip(floating, beside) {
            #expect(after.visible < before.visible, "\(after.label): the bar takes room")
            #expect(after.pane == before.pane, "\(after.label): and the pane is no wider for it")
            #expect(after.right <= after.visible, "\(after.label): cut off at the right")
            #expect(after.left >= 0, "\(after.label): cut off at the left")
            #expect(after.controls.map(\.size) == before.controls.map(\.size), "\(after.label)")
            for (was, overhang) in zip(before.overhangs, after.overhangs) {
                #expect(overhang <= max(was, 0), "\(after.label): a table's last column cut off")
            }
        }
        let again = try measure(panel, .overlay)
        #expect(again.map(\.controls) == floating.map(\.controls))
        #expect(again.map(\.overhangs) == floating.map(\.overhangs))
    }

    @Test("one song: General, Permissions, Sharing, Attributes and Audio")
    func song() async throws {
        let (folder, file) = try SoundMetadataEditingTests.copy(
            "Sound/lavf-tagged.flac",
            as: "song.flac"
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try SoundMetadataEditingTests.controller(for: file)
        _ = try await SoundMetadataEditingTests.editor(of: controller)
        try expectClear(controller.view, tabs: 5)
    }

    @Test("a film's Video tab")
    func film() async throws {
        let (folder, file) = try SoundMetadataEditingTests.copy(
            "Matroska/lavf-hevc-hdr.mkv",
            as: "film.mkv"
        )
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try SoundMetadataEditingTests.controller(for: file)
        for _ in 0..<300 where controller.filmEditor == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(controller.filmEditor != nil)
        try expectClear(controller.view, tabs: 5)
    }

    @Test("several files: General, Permissions, Image and Audio")
    func several() async throws {
        let folder = try MetadataBatchSheet.selection()
        defer { try? FileManager.default.removeItem(at: folder) }
        let controller = try MetadataBatchSheet.controller(folder, MetadataBatchSheet.marked)
        try await MetadataBatchSheet.read(controller)
        try expectClear(controller.view, tabs: 4)
    }

    @Test("a server's file, whose panel has no tabs")
    func remote() throws {
        let location = SFTPLocation(host: "srv", username: "jane")
        let controller = RemoteAttributesController(
            entry: FileEntry(
                path: VFSPath(backend: .sftp(location), path: "/home/jane/report.txt"),
                name: "report.txt",
                kind: .file,
                byteSize: 10,
                modificationDate: Date(timeIntervalSince1970: 1_000_000),
                creationDate: Date(timeIntervalSince1970: 1_000_000),
                isHidden: false,
                permissions: 0o644,
                ownerName: "jane",
                groupName: "wheel",
                inode: 0
            ),
            backend: LocalBackend(),
            editability: RemoteAttributeEditability(editable: [.permissions])
        )
        try expectClear(controller.view, tabs: 1)
    }

    /// Sharing's margin was once set twice, which put its rows 16 pt further in and the end of its table
    /// out of sight.
    @Test("under a floating bar every tab's rows have the same 16 pt margin, and end in sight")
    func floating() throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "ScrollBarLayout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let panes = try measure(InfoPanelProbe.controller(for: folder).view, .overlay)
        #expect(panes.map(\.left) == [16, 16, 16, 16])
        #expect(panes.map(\.top) == [16, 16, 16, 16])
        let width = AttributesControllerLayout.noteWidth
        #expect(panes.map(\.right) == [16 + width, 16 + width, 16 + width, 16 + width])
        #expect(panes.allSatisfy { $0.right <= $0.visible })
    }

    @Test("a song's other tags that cannot be edited, in a table of their own")
    func readOnlyTags() throws {
        let table = MediaTagTableController(entries: [
            MediaTagEntry(name: "Lyrics", value: String(repeating: "Harbour lights ", count: 20))
        ])
        let row = AttributeRow.make(label: "Other tags:", view: table.makeView(width: 410))
        let width = AttributesControllerLayout.contentWidth
        let pane = AttributeRow.pane([row], width: width)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 200))
        pane.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(pane)
        NSLayoutConstraint.activate([
            host.widthAnchor.constraint(equalToConstant: width),
            host.heightAnchor.constraint(equalToConstant: 200),
            pane.topAnchor.constraint(equalTo: host.topAnchor),
            pane.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            pane.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            pane.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        try expectClear(host, tabs: 1)
    }
}
