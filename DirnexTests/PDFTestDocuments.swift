import AppKit
import CoreGraphics
import CoreText
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Documents for the PDF tab's tests: CoreGraphics writes the ordinary ones, and a few lines of PDF by hand
/// give the shapes it never writes.
enum PDFTestDocuments {
    /// One page per size, with a line of text on those `withText` says.
    static func draw(
        to url: URL,
        pages: [(size: CGSize, withText: Bool)],
        info: [CFString: Any] = [:]
    ) throws {
        var box = CGRect(origin: .zero, size: pages[0].size)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, info as CFDictionary))
        for page in pages {
            var pageBox = CGRect(origin: .zero, size: page.size)
            let boxData = Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox: boxData] as CFDictionary)
            if page.withText {
                context.textPosition = CGPoint(x: 72, y: 72)
                CTLineDraw(
                    CTLineCreateWithAttributedString(NSAttributedString(string: "Harbour")),
                    context
                )
            } else {
                context.setFillColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1)
                context.fill(CGRect(x: 72, y: 72, width: 200, height: 100))
            }
            context.endPDFPage()
        }
        context.closePDF()
    }

    /// A one-page document written by hand from its objects, numbered from 1, the catalog first and the
    /// page tree second; the cross-reference table is worked out here.
    static func handWritten(to url: URL, objects: [String]) throws {
        var bytes = Data("%PDF-1.4\n".utf8)
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(bytes.count)
            bytes.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let table = bytes.count
        var trailer = "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            trailer += String(format: "%010d 00000 n \n", offset)
        }
        trailer += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        bytes.append(Data(trailer.utf8))
        try bytes.write(to: url)
    }

    static func stream(_ dictionary: String, _ content: String) -> String {
        "<< \(dictionary) /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"
    }

    static let font = "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"
    static let words = "BT /F1 12 Tf 72 700 Td (Harbour) Tj ET"
}

/// Get Info's panel as the tab tests open it: on an item read from this disk, with its tabs and views to
/// look through.
@MainActor
enum InfoPanelProbe {
    static func controller(for url: URL) throws -> AttributesController {
        let entry = try LocalBackend().stat(at: .local(url.path))
        return try AttributesController(snapshot: AttributesSnapshot.read(entry))
    }

    static func tabView(of controller: AttributesController) throws -> NSTabView {
        var queue = [controller.view]
        while !queue.isEmpty {
            let view = queue.removeFirst()
            if let tabs = view as? NSTabView { return tabs }
            queue += view.subviews
        }
        throw CocoaError(.featureUnsupported)
    }

    static func views(in view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    /// The label showing `text` in the controller's last tab, once the tab's read has put it there.
    static func label(showing text: String, in controller: AttributesController) async throws -> NSTextField? {
        let tab = try #require(tabView(of: controller).tabViewItems.last?.view)
        let labels = { views(in: tab).compactMap { $0 as? NSTextField } }
        for _ in 0..<200 where !labels().contains(where: { $0.stringValue == text }) {
            try await Task.sleep(for: .milliseconds(10))
        }
        return labels().first { $0.stringValue == text }
    }

    /// The text of every label under `view`.
    static func texts(in view: NSView) -> [String] {
        views(in: view).compactMap { ($0 as? NSTextField)?.stringValue }
    }
}
