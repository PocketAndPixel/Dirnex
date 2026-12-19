import AppKit
import DirnexCore

/// Quick View's Metadata tab (PLAN.md §M46 ▸ Slice 12): what a film's, a song's, a picture's or a PDF's own
/// headers say of it, read-only, with a link that opens Get Info on the tab that changes it.
///
/// **One text view rather than Get Info's rows of fields.** Get Info's rows are pinned to its sheet's
/// 548 points, and a Quick View is as narrow as a pane or as wide as a screen: text reflows to either, a
/// long caption or comment wraps rather than being cut, a drag selects across rows and ⌘C copies them as
/// "Label  value" lines. The captions are a right-aligned column as wide as the widest of them, and a
/// value's further lines hang under its first.
///
/// The text view is a `QuickViewDocumentTextView`, which is what the window's key monitor knows as the
/// preview's own text: with it focused, Esc still closes Quick View and `1` / `2` still switch the tab.
@MainActor
final class QuickViewDetailsView: NSView, NSTextViewDelegate {
    typealias Field = SoundDetailsText.Field

    /// What the link at the top says, and so what Get Info will let the user do.
    enum Link: Equatable {
        /// "Edit…": Get Info changes this file.
        case edit
        /// "Get Info": Get Info shows this file and changes nothing of it, as for a PDF.
        case show

        var title: String {
            switch self {
            case .edit:
                String(
                    localized: "Edit…",
                    comment: "Edits a saved server (its context menu), or opens Get Info (Quick View's Metadata tab)."
                )
            case .show:
                LocalizedCatalog.command(for: "file.attributes")?.title ?? "Get Info"
            }
        }
    }

    let scrollView = NSScrollView()
    let textView = QuickViewDocumentTextView()
    /// What a click on the link does. Set by the surface, from its owner.
    var onFollowLink: (() -> Void)?
    /// The link on screen, `nil` while there is none. Internal, for the tests.
    private(set) var link: Link?
    /// The file shown as it was when read, `nil` while a note is up (`QuickViewDetailsRead.witness`).
    private(set) var witness: ArchiveUndoWitness?

    /// The link's address, which is only ever this view's own: a click on it is answered here.
    static let linkURL = URL(string: "dirnex-quickview:get-info")

    private static let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
    /// Between the captions' column and the values'.
    private static let columnGap: CGFloat = 10
    /// The captions' column grows to its widest caption within these.
    private static let captionWidths: ClosedRange<CGFloat> = 60...220
    /// A song's cover at its largest.
    private static let coverSide: CGFloat = 160

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        buildTextView()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Content

    /// A line in place of the details: "Reading…" while the file is read, or why it could not be.
    func showNote(_ note: String) {
        witness = nil
        link = nil
        present(NSAttributedString(
            string: note,
            attributes: [.font: Self.font, .foregroundColor: NSColor.secondaryLabelColor]
        ))
    }

    /// The details in `sections`, a song's `cover` above them and `link` above both, read from the file as
    /// `witness` says it was.
    func show(
        _ sections: [[Field]],
        cover: NSImage? = nil,
        link: Link?,
        witness: ArchiveUndoWitness?
    ) {
        self.witness = witness
        self.link = link
        let captions = sections.joined().map(\.label)
        let style = Self.rowStyle(captionWidth: Self.captionWidth(for: captions))
        let text = NSMutableAttributedString()
        if let link {
            text.append(Self.linkParagraph(link, style: style))
        }
        if let cover {
            text.append(Self.coverParagraph(cover, style: style))
        }
        for (index, section) in sections.enumerated() {
            for (row, field) in section.enumerated() {
                let starts = index > 0 && row == 0
                text.append(Self.row(field, style: starts ? Self.sectionStyle(style) : style))
            }
        }
        present(text)
    }

    func clearDetails() {
        witness = nil
        link = nil
        textView.string = ""
    }

    private func present(_ text: NSAttributedString) {
        textView.textStorage?.setAttributedString(text)
        // Back to the top for each new file, as the text backend does.
        textView.scroll(.zero)
    }

    // MARK: - The link

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard (link as? URL) == Self.linkURL else { return false }
        onFollowLink?()
        return true
    }

    // MARK: - Building the text

    /// The captions' column: as wide as the widest caption, within ``captionWidths``.
    private static func captionWidth(for captions: [String]) -> CGFloat {
        let widest = captions.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max(
        ) ?? 0
        return min(max(widest.rounded(.up), captionWidths.lowerBound), captionWidths.upperBound)
    }

    /// A row's paragraph: the caption right-aligned against its column, the value after it, and the
    /// value's further lines hanging under its first.
    private static func rowStyle(captionWidth: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        let valueColumn = captionWidth + columnGap
        style.tabStops = [
            NSTextTab(textAlignment: .right, location: captionWidth),
            NSTextTab(textAlignment: .left, location: valueColumn)
        ]
        style.headIndent = valueColumn
        style.paragraphSpacing = 4
        return style
    }

    /// The first row of a group after the first, set apart from the one before it.
    private static func sectionStyle(_ row: NSParagraphStyle) -> NSParagraphStyle {
        let style = row.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        style.paragraphSpacingBefore = 12
        return style
    }

    private static func row(_ field: Field, style: NSParagraphStyle) -> NSAttributedString {
        let text = NSMutableAttributedString(
            string: "\t\(field.label)\t",
            attributes: [
                .font: font,
                .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: style
            ]
        )
        // Its own lines go on in the same paragraph, so each hangs under the first.
        let value = field.value.split(whereSeparator: \.isNewline).joined(separator: "\u{2028}")
        text.append(NSAttributedString(
            string: value + "\n",
            attributes: [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]
        ))
        return text
    }

    /// The link, at the head of the values' column.
    private static func linkParagraph(_ link: Link, style: NSParagraphStyle) -> NSAttributedString {
        let paragraph = style.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        paragraph.paragraphSpacing = 12
        let text = NSMutableAttributedString(
            string: "\t\t",
            attributes: [.font: font, .paragraphStyle: paragraph]
        )
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: paragraph]
        attributes[.link] = linkURL
        text.append(NSAttributedString(string: link.title, attributes: attributes))
        text.append(
            NSAttributedString(string: "\n", attributes: [.font: font, .paragraphStyle: paragraph])
        )
        return text
    }

    /// A song's cover, in the values' column, no larger than ``coverSide``.
    private static func coverParagraph(_ cover: NSImage, style: NSParagraphStyle) -> NSAttributedString {
        let paragraph = style.mutableCopy() as? NSMutableParagraphStyle ?? NSMutableParagraphStyle()
        paragraph.firstLineHeadIndent = style.headIndent
        paragraph.paragraphSpacing = 12
        let attachment = NSTextAttachment()
        attachment.image = cover
        let size = cover.size
        let scale = min(1, coverSide / max(size.width, size.height, 1))
        attachment.bounds = CGRect(
            x: 0,
            y: 0,
            width: size.width * scale,
            height: size.height * scale
        )
        let text = NSMutableAttributedString(
            attributedString: NSAttributedString(attachment: attachment)
        )
        text.append(NSAttributedString(string: "\n"))
        text.addAttribute(
            .paragraphStyle,
            value: paragraph,
            range: NSRange(location: 0, length: text.length)
        )
        return text
    }

    // MARK: - Layout

    /// The text backend's non-editable, width-tracking text view, in a proportional font: these are a
    /// form's captions and values, not a file's columns.
    private func buildTextView() {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = true
        textView.isAutomaticLinkDetectionEnabled = false
        textView.drawsBackground = true
        textView.backgroundColor = .textBackgroundColor
        textView.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .cursor: NSCursor.pointingHand
        ]
        textView.delegate = self
        textView.textContainerInset = NSSize(width: 16, height: 18)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = .zero
        let unbounded = CGFloat.greatestFiniteMagnitude
        textView.maxSize = NSSize(width: unbounded, height: unbounded)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: unbounded)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .textBackgroundColor
        scrollView.documentView = textView
        addSubview(scrollView)
        NSLayoutConstraint.activate([
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }
}
