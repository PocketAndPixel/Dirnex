import DirnexCore
import Foundation

/// The words Get Info's PDF tab says a document in (PLAN.md §M46 ▸ Slice 9): the core reads
/// CoreGraphics' answer into numbers, and this lays them out as rows in the user's language.
///
/// A page's size is said in the units its paper was made in, so A4 is 210 × 297 mm and Letter 8.5 × 11
/// in wherever it is read; a size of its own is said in the units of the user's region. The paper's
/// name, a title, an author and a program's name are the file's own or a standard's, and stay as they
/// are.
enum PDFDetailsText {
    typealias Field = SoundDetailsText.Field

    /// The rows in groups, each group under a line: what the document says of itself, its pages and
    /// what its encryption allows, and when and in what it was made. A group with nothing in it is left
    /// out.
    static func sections(_ details: PDFDetails) -> [[Field]] {
        [words(details), document(details), provenance(details)].filter { !$0.isEmpty }
    }

    /// Title, author, subject and keywords.
    static func words(_ details: PDFDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, PhotoDetailsText.titleLabel, details.title)
        add(&fields, String(
            localized: "Author:",
            comment: "Get Info's PDF tab: who the document says wrote it."
        ), details.author)
        add(&fields, String(
            localized: "Subject:",
            comment: "Get Info's PDF tab: what the document says it is about."
        ), details.subject)
        add(&fields, PhotoDetailsText.keywordsLabel, details.keywords)
        return fields
    }

    /// The pages, their size, whether they hold text, what the encryption allows, and the version.
    static func document(_ details: PDFDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, pagesLabel, details.pageCount.formatted())
        add(&fields, pageSizeLabel, pageSizes(details.pageSizes))
        add(&fields, textLabel, text(details))
        add(&fields, securityLabel, protection(details.protection))
        add(&fields, versionLabel, details.version?.description)
        return fields
    }

    /// When the document says it was made and last changed, the program it was made in, and the one
    /// that wrote the PDF where that is another.
    static func provenance(_ details: PDFDetails) -> [Field] {
        var fields: [Field] = []
        add(&fields, String(
            localized: "Content created:",
            comment: "Get Info's PDF tab: when the document says it was made, not when the file was."
        ), details.created.map(date))
        add(&fields, String(
            localized: "Content modified:",
            comment: "Get Info's PDF tab: when the document says it was last changed, not the file."
        ), details.modified.map(date))
        add(&fields, String(
            localized: "Application:",
            comment: "Get Info's Video, Audio, Image and PDF tabs: the program that wrote the file."
        ), details.creator)
        add(&fields, String(
            localized: "PDF producer:",
            comment: "Get Info's PDF tab: the program that turned the document into a PDF, \"Quartz PDFContext\"."
        ), details.distinctProducer)
        return fields
    }

    /// When the document says it was made or changed, in this Mac's zone, as Preview and the General tab
    /// say a date: CoreGraphics writes its dates in UTC, and "23:54 GMT+0" under a General tab saying 01:54
    /// the next morning reads as two different moments. A date with no offset names no moment, and is said
    /// as written, as the Image tab says a camera's clock.
    static func date(_ value: PhotoDate) -> String {
        guard value.utcOffset != nil, value.hour != nil else { return PhotoDetailsText.date(value) }
        return value.date.formatted(date: .abbreviated, time: .standard)
    }

    // MARK: - Pages

    /// The first page's size, and how many others there are: "A4 · 210 × 297 mm and 2 other sizes".
    static func pageSizes(_ sizes: [PDFDetails.PageSize]) -> String? {
        guard let first = sizes.first else { return nil }
        guard sizes.count > 1 else { return pageSize(first) }
        return String(
            localized: "\(pageSize(first)) and \(sizes.count - 1) other sizes",
            comment: """
            Get Info's PDF tab: the first page's size, %1$@ ("A4 · 210 × 297 mm"), when %2$lld other sizes \
            follow it. Plural on the second.
            """
        )
    }

    /// Every size with how many pages have it, a line each: the row's tooltip where there are several.
    static func pageSizeBreakdown(_ sizes: [PDFDetails.PageSize]) -> String? {
        guard sizes.count > 1 else { return nil }
        return sizes.map { size in
            String(
                localized: "\(pageSize(size)): \(size.pageCount) pages",
                comment: """
                Get Info's PDF tab, the page size's tooltip: a size, %1$@ ("A4 · 210 × 297 mm"), and how \
                many pages, %2$lld, come in it. Plural on the second.
                """
            )
        }.joined(separator: "\n")
    }

    /// "A4 · 210 × 297 mm", "A4 landscape · 297 × 210 mm", "US Letter · 8.5 × 11 in", or the measure alone
    /// for a size of its own.
    static func pageSize(_ size: PDFDetails.PageSize) -> String {
        let measure = measurement(size)
        guard let paper = size.paper else { return measure }
        let name = paperName(paper)
        let named = size.isLandscape
            ? String(
                localized: "\(name) landscape",
                comment: "Get Info's PDF tab: a paper turned on its side; %@ is its name, \"A4\" or \"US Letter\"."
            )
            : name
        return "\(named) · \(measure)"
    }

    /// The sides in millimetres or inches: the paper's own units, or the region's for a size of its own.
    static func measurement(_ size: PDFDetails.PageSize) -> String {
        let metric = size.paper?.isMetric ?? (Locale.current.measurementSystem != .us)
        let unit: UnitLength = metric ? .millimeters : .inches
        let width = metric ? size.millimetres.width : size.width / 72
        let height = metric ? size.millimetres.height : size.height / 72
        // Whole millimetres, and inches to the quarter a North American paper is cut to.
        let number = FloatingPointFormatStyle<Double>.number.precision(
            .fractionLength(metric ? 0...0 : 0...2)
        )
        let side = Measurement(value: height, unit: unit).formatted(
            .measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: number)
        )
        return "\(width.formatted(number)) × \(side)"
    }

    /// A paper's name. The ISO sizes are named alike in every language; the North American ones by the
    /// names macOS's own print dialog gives them.
    static func paperName(_ paper: PaperSize) -> String {
        switch paper {
        case .a0, .a1, .a2, .a3, .a4, .a5, .a6, .b4, .b5: paper.rawValue.uppercased()
        case .letter:
            String(
                localized: "US Letter",
                comment: "A paper size, 8.5 × 11 inches. Keep the English where printers in the language do."
            )
        case .legal:
            String(
                localized: "US Legal",
                comment: "A paper size, 8.5 × 14 inches. Keep the English where printers in the language do."
            )
        case .tabloid:
            String(
                localized: "Tabloid",
                comment: "A paper size, 11 × 17 inches. Keep the English where printers in the language do."
            )
        case .executive:
            String(
                localized: "Executive",
                comment: "A paper size, 7.25 × 10.5 inches. Keep the English where printers in the language do."
            )
        case .statement:
            String(
                localized: "Statement",
                comment: "A paper size, 5.5 × 8.5 inches. Keep the English where printers in the language do."
            )
        }
    }

    // MARK: - Text and encryption

    /// Whether the pages hold text a person can search and copy, or are pictures of it, as a scanner
    /// leaves them. Nothing where the pages could not be read.
    static func text(_ details: PDFDetails) -> String? {
        guard let withText = details.pagesWithText, details.pageCount > 0,
              !details.pageSizes.isEmpty else { return nil }
        if withText == details.pageCount {
            return String(
                localized: "On every page",
                comment: "Get Info's PDF tab, the Text row: every page holds text that can be searched and copied."
            )
        }
        if withText == 0 {
            return String(
                localized: "None: the pages are pictures",
                comment: "Get Info's PDF tab, the Text row: no page holds text; they are pictures, as a scan is."
            )
        }
        return String(
            localized: "On \(withText) of \(details.pageCount) pages",
            comment: """
            Get Info's PDF tab, the Text row: %1$lld pages hold text, of %2$lld in the document. Plural \
            on the second.
            """
        )
    }

    /// What the encryption allows, or nothing for a document that is not encrypted.
    static func protection(_ protection: PDFDetails.Protection) -> String? {
        switch protection {
        case .none:
            return nil
        case .passwordToOpen:
            return String(
                localized: "Needs a password to open",
                comment: "Get Info's PDF tab, the Security row: the document opens only with its password."
            )
        case let .restricted(withheld) where withheld.isEmpty:
            return String(
                localized: "Encrypted, with no restrictions",
                comment: "Get Info's PDF tab, the Security row: encrypted, but it allows everything."
            )
        case let .restricted(withheld):
            let list = withheldWords(withheld).formatted(.list(type: .and))
            return String(
                localized: "Not allowed: \(list)",
                comment: """
                Get Info's PDF tab, the Security row: what the document's owner does not allow; %@ is a \
                list, "printing, copying and changes".
                """
            )
        }
    }

    /// The permissions withheld, in the order a person asks about them.
    static func withheldWords(_ withheld: PDFDetails.Permissions) -> [String] {
        var words: [String] = []
        if withheld.contains(.lowQualityPrinting) {
            words.append(String(
                localized: "printing",
                comment: "Get Info's PDF tab: in the list of what a document does not allow, printing it."
            ))
        } else if withheld.contains(.highQualityPrinting) {
            words.append(String(
                localized: "high-quality printing",
                comment: """
                Get Info's PDF tab: in the list of what a document does not allow; it prints only at low \
                quality.
                """
            ))
        }
        let rest: [(PDFDetails.Permissions, String)] = [
            (.copying, String(
                localized: "copying",
                comment: """
                Get Info's PDF tab: in the list of what a document does not allow, copying its text and \
                pictures.
                """
            )),
            (.changes, String(
                localized: "changes",
                comment: "Get Info's PDF tab: in the list of what a document does not allow, changing it."
            )),
            (.assembly, String(
                localized: "adding, turning or removing pages",
                comment: "Get Info's PDF tab: in the list of what a document does not allow."
            )),
            (.commenting, String(
                localized: "comments",
                comment: "Get Info's PDF tab: in the list of what a document does not allow, adding comments."
            )),
            (.formFilling, String(
                localized: "filling in forms",
                comment: "Get Info's PDF tab: in the list of what a document does not allow."
            )),
            (.accessibility, String(
                localized: "reading aloud by assistive apps",
                comment: """
                Get Info's PDF tab: in the list of what a document does not allow, a screen reader taking \
                its text.
                """
            ))
        ]
        words += rest.filter { withheld.contains($0.0) }.map(\.1)
        return words
    }
}

/// The captions the tab checks for, and the helper the rows share.
extension PDFDetailsText {
    static var pagesLabel: String {
        String(localized: "Pages:", comment: "Get Info's PDF tab: how many pages the document has.")
    }

    static var pageSizeLabel: String {
        String(
            localized: "Page size:",
            comment: "Get Info's PDF tab: the size of the pages, \"A4 · 210 × 297 mm\"."
        )
    }

    static var textLabel: String {
        String(
            localized: "Text:",
            comment: "Get Info's PDF tab: whether the pages hold text that can be searched and copied."
        )
    }

    static var securityLabel: String {
        String(
            localized: "Security:",
            comment: "Field label: Connect's FTP security mode, and Get Info's encryption of a PDF."
        )
    }

    static var versionLabel: String {
        String(
            localized: "Version:",
            comment: "Get Info's PDF and App tabs: the PDF's version, \"1.7\", or the app's, \"2.4.1 (2410)\"."
        )
    }

    static func add(_ fields: inout [Field], _ label: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        fields.append(Field(label: label, value: value))
    }
}
