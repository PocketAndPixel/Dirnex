import AppKit
import CoreGraphics
import CoreText
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Get Info's PDF tab over documents written for each test (PLAN.md §M46 ▸ Slice 9): CoreGraphics writes
/// the ordinary ones, encrypted ones included, and a few lines of PDF by hand give the shapes it never
/// writes: a page whose fonts it inherits from the page tree, and text drawn inside a form.
@Suite("Get Info ▸ the PDF tab over real documents")
@MainActor
struct PDFTabTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    // MARK: - Documents

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(
            path: "PDFTab-\(UUID().uuidString)"
        )
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: - The panel

    private func fields(of controller: AttributesController) async throws -> [PDFDetailsText.Field] {
        _ = controller.view
        for _ in 0..<300 where controller.pdfFields == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(controller.pdfFields)
    }

    private func value(_ label: String, in fields: [PDFDetailsText.Field]) -> String? {
        fields.first { $0.label == label }?.value
    }

    // MARK: - The tab

    @Test(
        "a document gets a PDF tab, last: its words, its pages and their size, its text, and what made it"
    )
    func documentTab() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "Report.pdf")
        let a4 = CGSize(width: 595.28, height: 841.89)
        try PDFTestDocuments.draw(
            to: url,
            pages: [(a4, true), (a4, true), (CGSize(width: 792, height: 612), false)],
            info: [
                kCGPDFContextTitle: "Harbour Report",
                kCGPDFContextAuthor: "A. Writer",
                kCGPDFContextSubject: "Boats",
                kCGPDFContextKeywords: "harbour, boats",
                kCGPDFContextCreator: "Example Writer 2"
            ]
        )

        let controller = try InfoPanelProbe.controller(for: url)
        let tabs = try InfoPanelProbe.tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        #expect(tabs.tabViewItems.last?.label == "PDF", "the same word in every language")
        #expect(controller.offersPDFTab && !controller.offersAppTab && !controller.offersPhotoTab)

        let fields = try await fields(of: controller)
        #expect(
            Array(fields.prefix(4).map(\.value)) == [
                "Harbour Report",
                "A. Writer",
                "Boats",
                "harbour, boats"
            ]
        )
        #expect(value(PDFDetailsText.pagesLabel, in: fields) == 3.formatted())
        let size = try #require(value(PDFDetailsText.pageSizeLabel, in: fields))
        #expect(size.hasPrefix("A4 · 210 × 297"))
        #expect(value(PDFDetailsText.textLabel, in: fields) == String(
            localized: "On \(2) of \(3) pages",
            comment: """
            Get Info's PDF tab, the Text row: %1$lld pages hold text, of %2$lld in the document. Plural \
            on the second.
            """
        ))
        #expect(value(PDFDetailsText.securityLabel, in: fields) == nil, "not encrypted")
        #expect(value(PDFDetailsText.versionLabel, in: fields)?.wholeMatch(of: /\d\.\d/) != nil)
        let values = fields.map(\.value)
        #expect(values.contains("Example Writer 2"))
        #expect(
            values.contains { $0.contains("Quartz PDFContext") },
            "CoreGraphics names itself the producer"
        )

        // The other size is in the size's tooltip.
        let container = try #require(tabs.tabViewItems.last?.view)
        let sizeField = InfoPanelProbe.views(in: container)
            .compactMap { $0 as? NSTextField }
            .first { $0.stringValue == size }
        #expect(sizeField?.toolTip?.components(separatedBy: "\n").count == 2)
        if readsEnglish {
            let half = 8.5.formatted(.number.precision(.fractionLength(0...2)))
            #expect(size == "A4 · 210 × 297 mm and 1 other size")
            #expect(
                sizeField?.toolTip == "A4 · 210 × 297 mm: 2 pages\nUS Letter landscape · 11 × \(half) in: 1 page"
            )
        }
    }

    @Test(
        "a scan's pages are pictures, and text drawn in a form or with fonts the page inherits still counts"
    )
    func whereTextIs() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let pictures = folder.appending(path: "scan.pdf")
        try PDFTestDocuments.draw(to: pictures, pages: [(CGSize(width: 612, height: 792), false)])

        let inherited = folder.appending(path: "inherited.pdf")
        try PDFTestDocuments.handWritten(to: inherited, objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> >>",
            "<< /Type /Page /Parent 2 0 R /Contents 5 0 R >>",
            PDFTestDocuments.font,
            PDFTestDocuments.stream("", PDFTestDocuments.words)
        ])

        let form = folder.appending(path: "form.pdf")
        try PDFTestDocuments.handWritten(to: form, objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 612 792] >>",
            "<< /Type /Page /Parent 2 0 R /Resources << /XObject << /X1 4 0 R >> >> /Contents 5 0 R >>",
            PDFTestDocuments.stream(
                "/Type /XObject /Subtype /Form /BBox [0 0 612 792] /Resources << /Font << /F1 6 0 R >> >>",
                PDFTestDocuments.words
            ),
            PDFTestDocuments.stream("", "/X1 Do"),
            PDFTestDocuments.font
        ])

        let none = String(
            localized: "None: the pages are pictures",
            comment: "Get Info's PDF tab, the Text row: no page holds text; they are pictures, as a scan is."
        )
        let every = String(
            localized: "On every page",
            comment: "Get Info's PDF tab, the Text row: every page holds text that can be searched and copied."
        )
        let label = PDFDetailsText.textLabel
        #expect(
            try await value(label, in: fields(of: InfoPanelProbe.controller(for: pictures))) == none
        )
        #expect(
            try await value(label, in: fields(of: InfoPanelProbe.controller(for: inherited))) == every
        )
        #expect(
            try await value(label, in: fields(of: InfoPanelProbe.controller(for: form))) == every
        )
        let paper = try await value(
            PDFDetailsText.pageSizeLabel,
            in: fields(of: InfoPanelProbe.controller(for: form))
        )
        #expect(paper?.hasPrefix(PDFDetailsText.paperName(.letter)) == true)
    }

    @Test("a turned page is said the way it is read")
    func turnedPage() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "turned.pdf")
        try PDFTestDocuments.handWritten(to: url, objects: [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Rotate 90 >>"
        ])
        let size = try await value(
            PDFDetailsText.pageSizeLabel,
            in: fields(of: InfoPanelProbe.controller(for: url))
        )
        #expect(size?.contains("297 × 210") == true)
        if readsEnglish { #expect(size == "A4 landscape · 297 × 210 mm") }
    }

    @Test(
        "a document that needs a password says so and counts its pages, and shows none of its scrambled words"
    )
    func locked() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "locked.pdf")
        try PDFTestDocuments.draw(
            to: url,
            pages: [(CGSize(width: 612, height: 792), true), (CGSize(width: 612, height: 792), true)],
            info: [
                kCGPDFContextTitle: "Harbour Report",
                kCGPDFContextOwnerPassword: "owner",
                kCGPDFContextUserPassword: "user"
            ]
        )
        let fields = try await fields(of: InfoPanelProbe.controller(for: url))
        #expect(fields.map(\.label) == [
            PDFDetailsText.pagesLabel, PDFDetailsText.securityLabel, PDFDetailsText.versionLabel
        ])
        #expect(value(PDFDetailsText.pagesLabel, in: fields) == 2.formatted())
        #expect(
            value(PDFDetailsText.securityLabel, in: fields) == PDFDetailsText.protection(
                .passwordToOpen
            )
        )
    }

    @Test("a document its owner restricted lists what it withholds")
    func restricted() async throws {
        let folder = try folder()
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
        let fields = try await fields(of: InfoPanelProbe.controller(for: url))
        #expect(fields.first?.value == "Harbour Report", "it opens, so its words read")
        // CoreGraphics takes the screen reader's access away with copying.
        let withheld: PDFDetails.Permissions = [
            .lowQualityPrinting,
            .highQualityPrinting,
            .copying,
            .accessibility
        ]
        #expect(value(PDFDetailsText.securityLabel, in: fields)
            == PDFDetailsText.protection(.restricted(withheld: withheld)))
    }

    @Test("a file the name promised and the bytes do not deliver says so in the tab")
    func damaged() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appending(path: "broken.pdf")
        try Data("not a document at all".utf8).write(to: url)

        let controller = try InfoPanelProbe.controller(for: url)
        let tabs = try InfoPanelProbe.tabView(of: controller)
        #expect(tabs.numberOfTabViewItems == 5)
        let container = try #require(tabs.tabViewItems.last?.view)
        let failure = String(
            localized: "Couldn’t read this document.",
            comment: "Get Info's PDF tab, when the file is damaged or not the PDF its name says."
        )
        for _ in 0..<200 where !InfoPanelProbe.texts(in: container).contains(failure) {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(InfoPanelProbe.texts(in: container).contains(failure))
        #expect(controller.pdfFields == nil)
    }

    @Test("anything else keeps four tabs: a folder named like a PDF, a link to one, another name")
    func noPDFTab() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let document = folder.appending(path: "Report.pdf")
        try PDFTestDocuments.draw(to: document, pages: [(CGSize(width: 612, height: 792), true)])
        let renamed = folder.appending(path: "Report.data")
        try FileManager.default.copyItem(at: document, to: renamed)
        let link = folder.appending(path: "Link.pdf")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: document)
        let named = folder.appending(path: "Drafts.pdf")
        try FileManager.default.createDirectory(at: named, withIntermediateDirectories: false)

        for url in [renamed, link, named] {
            let controller = try InfoPanelProbe.controller(for: url)
            #expect(
                try InfoPanelProbe.tabView(of: controller).numberOfTabViewItems == 4,
                "\(url.lastPathComponent)"
            )
            #expect(!controller.offersPDFTab)
        }
    }
}
