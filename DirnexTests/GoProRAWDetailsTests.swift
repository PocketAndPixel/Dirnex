import AppKit
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// A GoPro RAW's metadata in Get Info's Image tab and Quick View's Metadata tab (PLAN.md §M46 ▸ Slice 13).
///
/// macOS gives `.gpr` no type, so ImageIO's list of names leaves it out, though ImageIO reads a GoPro RAW's
/// metadata whole. A file so named is a picture once its first bytes are a DNG's, and `.gpr` is not GoPro's
/// alone, so a Gerber file so named is not. The routing is pinned on made-up files; what the tab shows is
/// read from a real HERO7 file where the RAW suite's is on this Mac, and skipped elsewhere.
@Suite("Get Info and Quick View ▸ a GoPro RAW's metadata")
@MainActor
struct GoProRAWDetailsTests {
    /// What a HERO7 file opens with, then bytes of no account. ImageIO reads nothing from it, so the tab
    /// it gets says it could not; which files get the tab is what these pin.
    private static let goProHead = Data([0x49, 0x49, 0x2A, 0x00, 0x08, 0x00, 0x00, 0x00])

    /// A GoPro RAW's head, a Gerber file, an empty file and a folder, each named `.gpr`.
    private static func files(in tree: TempDirectory) throws -> (goPro: [URL], others: [URL]) {
        let upper = tree.root.appendingPathComponent("GOPR0001.GPR")
        let lower = tree.root.appendingPathComponent("gopr0002.gpr")
        try goProHead.write(to: upper)
        try goProHead.write(to: lower)
        let gerber = try tree.write("board.gpr", contents: "G04 Gerber layer*\nX0Y0D02*\n")
        let empty = try tree.write("empty.GPR", contents: "")
        let folder = tree.root.appendingPathComponent("folder.GPR", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return ([upper, lower], [gerber, empty, folder])
    }

    // MARK: - Which files

    @Test(
        "a .gpr is a picture when it opens as a DNG; a Gerber file, an empty file and a folder are not"
    )
    func routesByTheBytes() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (goPro, others) = try Self.files(in: tree)

        for url in goPro {
            let name = url.lastPathComponent
            #expect(FileDetailsKind.of(fileAt: url) == .photo, "\(name)")
            #expect(QuickViewPreviewView.detailsKind(of: url) == .photo, "\(name)")
            #expect(QuickViewPreviewView.dualStyleKind(of: url) == .details(.photo), "\(name)")
        }
        for url in others {
            let name = url.lastPathComponent
            #expect(
                FileDetailsKind.of(fileNamed: name) == .photo,
                "by its name alone, \(name) may be"
            )
            #expect(FileDetailsKind.of(fileAt: url) == nil, "\(name)")
            #expect(QuickViewPreviewView.detailsKind(of: url) == nil, "\(name)")
            #expect(QuickViewPreviewView.dualStyleKind(of: url) == nil, "\(name)")
        }
    }

    @Test("Get Info gives a GoPro RAW its Image tab, and a Gerber file only the four every item has")
    func getInfoTab() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (goPro, others) = try Self.files(in: tree)

        let raw = try InfoPanelProbe.controller(for: goPro[0])
        #expect(raw.offersPhotoTab)
        #expect(try InfoPanelProbe.tabView(of: raw).numberOfTabViewItems == 5)
        let gerber = try InfoPanelProbe.controller(for: others[0])
        #expect(!gerber.offersPhotoTab)
        #expect(try InfoPanelProbe.tabView(of: gerber).numberOfTabViewItems == 4)
    }

    @Test("the pane offers Quick View's link to Get Info for a GoPro RAW, and not for a Gerber file")
    func paneOffersTheLink() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let (goPro, others) = try Self.files(in: tree)
        let entries = try [goPro[0], others[0]].map { try LocalBackend().stat(at: .local($0.path)) }

        let hosted = windowedPane(showing: entries, at: .local(tree.root.path))
        defer { hosted.window.contentViewController = nil }
        var offered: [String: Bool] = [:]
        for index in entries.indices {
            hosted.pane.panel.moveCursor(to: index)
            let name = try #require(hosted.pane.panel.currentEntry?.name)
            offered[name] = hosted.pane.quickViewDetailsEntry != nil
        }
        #expect(offered == ["GOPR0001.GPR": true, "board.gpr": false])
    }

    // MARK: - A real GoPro RAW

    @Test(
        "a real GoPro RAW: its size from the DNG, its camera and exposure, read-only in both tabs",
        .enabled(
            if: FileManager.default.fileExists(atPath: QuickViewGoProRAWTests.liveGoProFile.path),
            "no GOPR4581.GPR"
        )
    )
    func realGoProRAW() async throws {
        let url = QuickViewGoProRAWTests.liveGoProFile
        #expect(QuickViewPreviewView.detailsKind(of: url) == .photo)

        let read = try QuickViewDetailsRead(url: url, kind: .photo)
        #expect(!read.isEditable, "so Quick View's link reads Get Info")
        guard case let .photo(details) = read.details else {
            Issue.record("read as \(read.details)")
            return
        }
        #expect(details.pixelWidth == 4000 && details.pixelHeight == 3000)
        #expect(details.camera == "GoPro HERO7 Black")
        #expect(details.fNumber == 2.8 && details.focalLengthIn35mmFilm == 15)

        // The words follow the test host's language, so they come from the tab's own wording.
        let dimensions = try #require(PhotoDetailsText.dimensions(details))
        let exposure = try #require(PhotoDetailsText.exposure(details))
        let controller = try InfoPanelProbe.controller(for: url)
        _ = controller.view // The tab, and the read behind it, are made with the view.
        for _ in 0..<500 where controller.photoFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        let values = try #require(controller.photoFields).map(\.value)
        #expect(values.contains(dimensions), "\(values)")
        #expect(values.contains("GoPro HERO7 Black"), "\(values)")
        #expect(values.contains(exposure), "\(values)")
        #expect(controller.photoEditor == nil, "a RAW is shown, not changed")
    }
}
