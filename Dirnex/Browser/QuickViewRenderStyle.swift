import Foundation

/// How Quick View draws a file that can honestly be shown two ways (PLAN.md §M16): as the bytes
/// somebody wrote, or as the document those bytes describe.
///
/// Pure presentation, so it lives in the app rather than in `DirnexCore` — the twin of `RowDensity`
/// and `SizeVizDisplayMode`, and the same division `TextPreview`'s own doc comment draws: the core
/// decodes bytes, the app decides which surface they land on.
///
/// Which files offer both is `QuickViewPreviewView.dualStyleKind(of:)` — HTML since §M16, Markdown
/// since §M18, CSV, TSV and JSON since 2026-09-15, XML since 2026-09-16, RTF since §M39 — and the
/// single predicate is the point: the same question used to be spelled three times. Everything else
/// has one honest rendering and ignores this entirely — a photograph has no source, and a `.txt` has
/// no document.
enum QuickViewRenderStyle: String, CaseIterable, Identifiable {
    /// The file's own text, in the same monospaced, selectable view every other text file gets.
    case source
    /// The document the file describes, rendered in-process — a page, a table or a tree.
    case rendered

    var id: String { rawValue }

    /// The default for a page, and the milestone's headline decision: a file manager shows you the
    /// file. A rendered page hides exactly what a user opening `index.html` in a *file manager* most
    /// often wants to see, and `2` is one key away. A table and a tree are the exceptions, and say why
    /// in `QuickViewDualStyleKind`.
    static let `default` = QuickViewRenderStyle.source

    /// The digit that selects this style — Lister's convention, where the view modes are numbered
    /// from 1 in the order they are listed.
    var digit: String {
        switch self {
        case .source: "1"
        case .rendered: "2"
        }
    }

    /// The style `digit` selects, or `nil` for any other key. Keyed by the *character* rather than
    /// a key code, so a non-US layout and the numeric keypad both work (docs/NOTES.md: letters and
    /// digits arrive with `keyCode == 0` under synthetic input, and layouts move the codes around).
    static func style(forDigit digit: String) -> QuickViewRenderStyle? {
        allCases.first { $0.digit == digit }
    }

    /// The short form the preview's header draws — a hint that the other style exists at all, in a
    /// strip that already carries the file's name and position. "1 Source · 2 Page" whole would
    /// crowd it, so each style names only itself and the digit says which key. What the rendered
    /// style is called depends on what it renders.
    ///
    /// A film's, a song's, a picture's and a PDF's two are the file and what its headers say of it
    /// (PLAN.md §M46 ▸ Slice 12): "1 Media · 2 Metadata", and "1 Document · 2 Metadata" for a PDF.
    func headerLabel(for kind: QuickViewDualStyleKind) -> String {
        switch (self, kind) {
        case (.source, .details(.pdf)):
            Self.documentLabel
        case (.source, .details):
            String(
                localized: "Media",
                comment: "Quick View header: a film, a song or a picture shown as itself, beside its Metadata."
            )
        case (.rendered, .details):
            String(
                localized: "Metadata",
                comment: "Quick View header: what a film's, a song's, a picture's or a PDF's own headers say of it."
            )
        case (.source, _):
            String(
                localized: "Source",
                comment: "Quick View header, short name for the source style"
            )
        case (.rendered, .page):
            String(
                localized: "Page",
                comment: "Quick View header, short name for the rendered style"
            )
        case (.rendered, .table):
            String(
                localized: "Table",
                comment: "Quick View header, short name for a CSV or TSV file drawn as a table of rows and columns"
            )
        case (.rendered, .json), (.rendered, .xml):
            String(
                localized: "Tree",
                comment: "Quick View header, short name for a JSON file drawn as a tree of keys and values"
            )
        // Not "Page": its Chinese is a *web* page, and an RTF file is a letter or a manual.
        case (.rendered, .richText):
            Self.documentLabel
        }
    }

    /// "Document": an RTF file drawn as its formatted document, and a PDF drawn as its pages.
    private static var documentLabel: String {
        String(
            localized: "Document",
            comment: "Quick View header: an RTF file drawn as its formatted document, or a PDF as its pages."
        )
    }
}

/// The families of file that offer both styles, and what separates them: what the rendered
/// style is called, and which remembered choice a file follows (2026-09-15).
///
/// They remember separately because their defaults are opposite, and each is right for its family.
/// A page defaults to its source — a file manager shows you the file, and a rendered page hides what
/// someone opening `index.html` here usually wants to see. A table defaults to the table, because the
/// source of a CSV is exactly what nobody can read: every record one long line, wrapped into the pane
/// with nothing lined up. One shared choice would make pressing `1` on a CSV turn every web page into
/// source and pressing `2` on a page turn every CSV into a table, which is not what either key said.
///
/// JSON defaults to its tree for the table's reason — a minified file, an API dump or a source map is
/// one line — and remembers apart from the table too, which was the user's choice: `1` on a JSON file
/// changes JSON files only.
///
/// RTF defaults to its document for a reason of its own: that is all it ever showed before it had a
/// source, and a letter's control words are what nobody opening it is looking for.
enum QuickViewDualStyleKind: Equatable {
    /// HTML and Markdown: the markup, or the page it describes.
    case page
    /// CSV and TSV: the delimited text, or a table of its rows and columns.
    case table
    /// JSON and its family: the text, or a tree of its keys and values — which, for a list of like
    /// objects, is drawn as a table (`QuickViewPreviewView+Tree`).
    case json
    /// XML and property lists: the text, or a tree of elements and attributes, or of keys and values —
    /// a table, for a list of like elements (2026-09-16). Apart from JSON, for JSON's reason.
    case xml
    /// RTF: its control words, or the formatted document `NSAttributedString` reads (PLAN.md §M39 ▸
    /// Slice 3). It opens on the document, which is all it showed before it had a source, and an RTFD
    /// package or an OpenDocument file is not in it: neither is text.
    case richText
    /// A film, a song, a picture or a PDF: the file as the player, the image view or `PDFView` draws it
    /// (`source`, the digit `1`), or what its own headers say of it, as Get Info's fifth tab does
    /// (`rendered`, `2`), PLAN.md §M46 ▸ Slice 12. The four remember one choice between them: someone
    /// reading a folder's photos for their dates wants the next film's dates too. It opens on the file.
    case details(FileDetailsKind)

    /// Whether the family's first style is the file's own text, which the text backend draws. A film's,
    /// a song's, a picture's or a PDF's is the file drawn as itself.
    var hasSource: Bool {
        if case .details = self { return false }
        return true
    }

    /// The style a file of this family opens in until the user picks the other.
    var defaultStyle: QuickViewRenderStyle {
        switch self {
        case .page, .details: .default
        case .table, .json, .xml, .richText: .rendered
        }
    }
}
