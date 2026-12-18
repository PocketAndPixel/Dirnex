import AppKit
import CoreGraphics
import DirnexCore

/// The PDF tab: a document's pages and their size, what it says of itself, whether its pages hold text,
/// and what its encryption allows (PLAN.md §M46 ▸ Slice 9).
///
/// The Video, Audio and Image tabs' sibling, on their terms (``AttributesController+Media``): last, so ⌘1
/// to ⌘4 keep the four every item has; offered by the name and filled once the read is done; never for a
/// cloud placeholder, which reading would download. CoreGraphics reads the file here and the core reads
/// its answer (`PDFDetails`).
extension AttributesController {
    /// Whether the item gets a PDF tab.
    var offersPDFTab: Bool {
        snapshot.entry.kind == .file && !snapshot.entry.isDataless && !snapshot.isSymlink
            && (snapshot.entry.name as NSString).pathExtension.lowercased() == "pdf"
    }

    /// The tab's content: a note while the document is read, then what it says.
    func makePDFTab() -> NSView {
        makeMediaTab(
            reading: String(
                localized: "Reading the document…",
                comment: "Get Info's PDF tab, while the document is being read."
            ),
            failure: String(
                localized: "Couldn’t read this document.",
                comment: "Get Info's PDF tab, when the file is damaged or not the PDF its name says."
            ),
            read: { try PDFRead(url: $0) },
            pane: { $0.makePDFPane($1) }
        )
    }

    private func makePDFPane(_ read: PDFRead) -> NSView {
        let details = read.details
        let sections = PDFDetailsText.sections(details)
        pdfFields = sections.flatMap(\.self)
        let breakdown = PDFDetailsText.pageSizeBreakdown(details.pageSizes)
        // What the owner forbids is read whole: the longest list is seven items, and in Russian even
        // three ran past the sheet.
        return Self.sectionsPane(
            sections,
            toolTip: { $0.label == PDFDetailsText.pageSizeLabel ? breakdown : nil },
            wraps: { $0.label == PDFDetailsText.securityLabel }
        )
    }

    /// The rows of a details tab in their groups, a line between two groups, each row's tooltip the
    /// whole of its value or what `toolTip` gives for it, and the rows `wraps` names on as many lines
    /// as they take.
    static func sectionsPane(
        _ sections: [[PhotoDetailsText.Field]],
        toolTip: (PhotoDetailsText.Field) -> String? = { _ in nil },
        wraps: (PhotoDetailsText.Field) -> Bool = { _ in false }
    ) -> NSView {
        var rows: [NSView] = []
        for section in sections {
            if !rows.isEmpty { rows.append(AttributeRow.separator()) }
            rows += section.map { detailRow($0, toolTip: toolTip($0), wraps: wraps($0)) }
        }
        return AttributeRow.pane(rows, width: contentWidth)
    }
}

/// What the PDF tab reads off the main thread: CoreGraphics' answer, read into the core's terms there.
struct PDFRead: Sendable {
    let details: PDFDetails

    init(url: URL) throws {
        guard let document = CGPDFDocument(url as CFURL) else { throw CocoaError(
            .fileReadCorruptFile
        ) }
        var major: Int32 = 0
        var minor: Int32 = 0
        document.getVersion(majorVersion: &major, minorVersion: &minor)
        // A document that needs a password still counts its pages, but reads no page, and its Info
        // strings come back as ciphertext (docs/NOTES.md ▸ Previews: Quick Look, PDF and images).
        let unlocked = document.isUnlocked
        details = PDFDetails(
            version: major > 0 ? PDFDetails.Version(major: Int(major), minor: Int(minor)) : nil,
            pageCount: document.numberOfPages,
            pages: unlocked ? Self.pages(of: document) : [],
            info: unlocked ? Self.information(of: document) : [:],
            protection: PDFDetails.Protection(
                isEncrypted: document.isEncrypted,
                isUnlocked: unlocked,
                granted: document.accessPermissions.rawValue
            )
        )
    }

    /// Every page's shown box, rotation, and whether it names a font.
    private static func pages(of document: CGPDFDocument) -> [PDFDetails.Page] {
        guard document.numberOfPages > 0 else { return [] }
        return (1...document.numberOfPages).compactMap { number in
            guard let page = document.page(at: number) else { return nil }
            let box = page.getBoxRect(.cropBox)
            return PDFDetails.Page(
                width: box.width,
                height: box.height,
                rotation: Int(page.rotationAngle),
                hasText: page.dictionary.map(PDFPageFonts.namesFont) ?? false
            )
        }
    }

    /// The information dictionary's text entries, decoded: CoreGraphics reads PDFDocEncoding and
    /// UTF-16 alike.
    private static func information(of document: CGPDFDocument) -> [String: String] {
        guard let info = document.info else { return [:] }
        let entries = PDFStrings()
        CGPDFDictionaryApplyBlock(info, { key, object, _ in
            var string: CGPDFStringRef?
            if CGPDFObjectGetValue(object, .string, &string), let string,
               let text = CGPDFStringCopyTextString(string) as String? {
                entries.values[String(cString: key)] = text
            }
            return true
        }, nil)
        return entries.values
    }
}

/// The Info entries as the dictionary's walk collects them.
private final class PDFStrings {
    var values: [String: String] = [:]
}

/// Whether a page holds text: whether its resources, or a form's it draws, name a font.
///
/// Probed 2026-12-18 over the 124 PDFs on the development Mac, this agreed with PDFKit's `PDFPage.string`
/// on every document, at a cost of 67 ms for all 959 pages of a scanned book. Counting text operators with
/// `CGPDFScanner` does not: it does not step into a form, and missed the text of 2 documents drawn there.
enum PDFPageFonts {
    /// How deep into forms inside forms the walk goes, and how many it looks at on a page: enough for any
    /// document met, and a bound for one made to loop.
    private static let maximumDepth = 4
    private static let maximumForms = 64

    static func namesFont(_ page: CGPDFDictionaryRef) -> Bool {
        guard let resources = inheritedResources(of: page) else { return false }
        var pending = [(resources, 0)]
        var looked = 0
        while let (resources, depth) = pending.popLast(), looked < maximumForms {
            looked += 1
            var fonts: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(resources, "Font", &fonts), let fonts,
               CGPDFDictionaryGetCount(fonts) > 0 {
                return true
            }
            if depth < maximumDepth {
                pending += forms(in: resources).map { ($0, depth + 1) }
            }
        }
        return false
    }

    /// A page's resources, or those it inherits from the page tree above it.
    private static func inheritedResources(of page: CGPDFDictionaryRef) -> CGPDFDictionaryRef? {
        var node: CGPDFDictionaryRef? = page
        for _ in 0..<32 {
            guard let current = node else { return nil }
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(current, "Resources", &resources) { return resources }
            var parent: CGPDFDictionaryRef?
            node = CGPDFDictionaryGetDictionary(current, "Parent", &parent) ? parent : nil
        }
        return nil
    }

    /// The resources of each form XObject among `resources`.
    private static func forms(in resources: CGPDFDictionaryRef) -> [CGPDFDictionaryRef] {
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return [
        ] }
        let found = PDFForms()
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            var subtype: UnsafePointer<CChar>?
            var formResources: CGPDFDictionaryRef?
            if CGPDFObjectGetValue(object, .stream, &stream), let stream,
               let dictionary = CGPDFStreamGetDictionary(stream),
               CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype,
               String(cString: subtype) == "Form",
               CGPDFDictionaryGetDictionary(dictionary, "Resources", &formResources),
               let formResources {
                found.resources.append(formResources)
            }
            return true
        }, nil)
        return found.resources
    }
}

/// The forms' resources as the dictionary's walk collects them.
private final class PDFForms {
    var resources: [CGPDFDictionaryRef] = []
}
