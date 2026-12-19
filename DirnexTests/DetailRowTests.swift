import AppKit
import CoreGraphics
import DirnexCore
import Testing

@testable import Dirnex

/// A details tab's row whose value has to be read whole runs on to more lines inside the sheet (PLAN.md
/// §M46 ▸ Slice 9): a PDF's list of what its owner forbids was cut in the middle in Russian. The same
/// value in an ordinary row is the control, one line however long.
@Suite("Get Info ▸ a details row that wraps")
@MainActor
struct DetailRowTests {
    /// Everything a PDF's owner can forbid, which is longer than a row in any language.
    private var everything: String {
        PDFDetailsText.protection(.restricted(withheld: .all)) ?? ""
    }

    /// The row laid out at the top of a sheet-wide view, and its value field.
    private func laidOut(wraps: Bool) throws -> (row: NSView, value: NSTextField) {
        let field = PhotoDetailsText.Field(label: PDFDetailsText.securityLabel, value: everything)
        let row = AttributesController.detailRow(field, wraps: wraps)
        let host = NSView(frame: NSRect(
            x: 0, y: 0, width: AttributesControllerLayout.contentWidth, height: 400
        ))
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor)
        ])
        host.layoutSubtreeIfNeeded()
        let value = try #require(row.subviews.compactMap { $0 as? NSTextField }.last)
        return (row, value)
    }

    private var lineHeight: CGFloat {
        NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: NSFont.systemFontSize))
    }

    @Test("a wrapping value takes the lines it needs, inside the row, and shows all of itself")
    func wraps() throws {
        let (row, value) = try laidOut(wraps: true)
        #expect(value.stringValue == everything)
        #expect(value.frame.height > lineHeight * 1.5, "more than one line")
        // A label's frame reaches 2 pt past its text on each side; the layout keeps the text's box in the row.
        let box = value.alignmentRect(forFrame: value.frame)
        #expect(box.maxX <= AttributesControllerLayout.noteWidth + 0.5, "not past the row")
        #expect(row.frame.width <= AttributesControllerLayout.noteWidth + 0.5)
        #expect(value.toolTip == nil, "all of it is on screen, so a tooltip would only repeat it")
    }

    @Test("in the PDF tab, the Security row is the one that wraps")
    func securityRow() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "DetailRow-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "restricted.pdf")
        try PDFTestDocuments.draw(
            to: url,
            pages: [(CGSize(width: 612, height: 792), true)],
            info: [
                kCGPDFContextTitle: "Harbour Report",
                kCGPDFContextOwnerPassword: "owner",
                kCGPDFContextAllowsCopying: false,
                kCGPDFContextAllowsPrinting: false
            ]
        )
        let controller = try InfoPanelProbe.controller(for: url)
        _ = controller.view
        // CoreGraphics takes the screen reader's access away with copying.
        let security = try #require(PDFDetailsText.protection(.restricted(withheld: [
            .lowQualityPrinting, .highQualityPrinting, .copying, .accessibility
        ])))
        let row = try await InfoPanelProbe.label(showing: security, in: controller)
        #expect(row?.cell?.wraps == true)
        let title = try await InfoPanelProbe.label(showing: "Harbour Report", in: controller)
        #expect(title?.cell?.wraps == false, "the others stay on one line")
    }

    @Test("the same value in an ordinary row stays on one line, cut, with the whole in its tooltip")
    func ordinary() throws {
        let (_, value) = try laidOut(wraps: false)
        #expect(value.frame.height < lineHeight * 1.5)
        #expect(value.toolTip == everything)
    }
}
