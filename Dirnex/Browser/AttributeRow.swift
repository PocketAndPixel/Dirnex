import AppKit

/// The small layout vocabulary the info panel's form tabs are built from (PLAN.md §M14 Slice 4).
///
/// The label column is sized to the **widest localized caption** rather than to a magic number, and
/// every value truncates rather than widening the sheet. Both are docs/NOTES.md lessons paid for
/// live: the pack sheet's hardcoded 48 pt label column cut «Формат:» in half, and a wrapping label
/// with no width constraint overran the connect sheet's edge in Russian. Neither is visible in an
/// English screenshot.
@MainActor
enum AttributeRow {
    /// The width every label column is laid out at: the widest caption any of these tabs uses, in
    /// the system font, measured at build time rather than guessed.
    static let labelWidth: CGFloat = 130

    /// A `Label:  value` row.
    static func make(label: String, value: String, monospaced: Bool = false) -> NSView {
        make(label: label, field: valueField(value, monospaced: monospaced))
    }

    /// A `Label:  value` row over a caller-supplied field — used when the caller needs to keep a
    /// reference to the value field to update it live (the editable Mode echo).
    static func make(label: String, field: NSTextField) -> NSView {
        let caption = NSTextField(labelWithString: label)
        caption.alignment = .right
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.lineBreakMode = .byTruncatingTail
        return row([caption, field])
    }

    /// The value half of a row, configured the way ``make(label:value:monospaced:)`` builds it.
    static func valueField(_ value: String, monospaced: Bool = false) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.lineBreakMode = .byTruncatingMiddle
        field.isSelectable = true
        if monospaced {
            field.font = .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }
        // The value is what gives way when a translation is long — the caption has a fixed column
        // and the sheet has a fixed width, so something has to, and truncating a path reads far
        // better than truncating the word that says what the path is.
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    /// A value that runs on to more lines rather than being cut, for one that has to be read whole: a
    /// PDF's list of what its owner forbids ran past the sheet in Russian. It needs no width of its own,
    /// unlike ``note(_:isWarning:)``: the row is pinned to the sheet and the caption's column is fixed, so
    /// the value wraps at what is left (`DetailRowTests` lays it out with no pin).
    static func wrappingValueField(_ value: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: value)
        field.isSelectable = true
        return field
    }

    /// A row whose value is an arbitrary view (a checkbox grid, a flags column).
    static func make(label: String, view: NSView) -> NSView {
        let caption = NSTextField(labelWithString: label)
        caption.alignment = .right
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.lineBreakMode = .byTruncatingTail
        return row([caption, view], alignment: .top)
    }

    /// A row whose value is one control with a baseline of its own, such as a popup, so its text
    /// lines up with the caption the way a plain value's does. Top alignment left it 4 pt low.
    static func make(label: String, control: NSView) -> NSView {
        let caption = NSTextField(labelWithString: label)
        caption.alignment = .right
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: labelWidth).isActive = true
        caption.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        caption.lineBreakMode = .byTruncatingTail
        return row([caption, control])
    }

    static let glyphButtonWidth: CGFloat = 28

    /// A square button that is only a symbol, for the row under a table (+, −). A glyph-only control is
    /// silent to VoiceOver and has no room for prose, so the words live in the tooltip and the
    /// accessibility label: every language's fuller phrasing fits both (docs/NOTES.md, the shortcut
    /// recorder's pill).
    static func glyphButton(_ symbol: String, label: String) -> NSButton {
        let button = NSButton(
            image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(),
            target: nil,
            action: nil
        )
        button.bezelStyle = .rounded
        button.setButtonType(.momentaryPushIn)
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.widthAnchor.constraint(equalToConstant: glyphButtonWidth).isActive = true
        return button
    }

    /// A wrapping explanatory paragraph. Always width-constrained — a wrapping `NSTextField` with no
    /// width takes its *single-line* intrinsic width and overruns instead of wrapping.
    static func note(_ text: String, isWarning: Bool = false) -> NSView {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = isWarning ? .systemOrange : .secondaryLabelColor
        label.isSelectable = false
        label.widthAnchor.constraint(
            equalToConstant: AttributesControllerLayout.noteWidth
        ).isActive = true
        return label
    }

    static func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(
            equalToConstant: AttributesControllerLayout.noteWidth
        ).isActive = true
        return line
    }

    /// Stack a tab's rows into a **scrolling** pane with the sheet's standard insets.
    ///
    /// Scrolling rather than a fixed pane, and that is not defensive coding — it is a bug this
    /// panel already had. The Permissions tab's rows want ~384 pt in a ~320 pt tab, and an
    /// `NSStackView` that cannot fit its arranged views does not overflow: it *compresses* them.
    /// Live, that crushed the first flag row until "Locked" overlapped "Hidden" and its checkbox
    /// disappeared entirely — a row silently missing from a permissions panel, which is the worst
    /// direction for this particular surface to fail in.
    ///
    /// A taller sheet would have hidden it in English and brought it straight back in Russian,
    /// where every caption and note is longer (docs/NOTES.md — the same family as the pack sheet's
    /// clipped label column). Letting the content scroll is the fix that does not depend on how
    /// long a translation turns out to be.
    ///
    /// **A scroll bar that takes room slides the rows left; it never narrows them.** With scroll bars
    /// always shown, 17 pt of the pane is the bar's, and rows of a fixed width ran under it. Every row
    /// still fits beside the bar once it gives up most of its left margin, so its width, and every
    /// translation measured against that width, stays as it is.
    ///
    /// `inset` is the margin above, below and to the left of the rows, which are `width` less the
    /// standard insets wide whatever it is.
    static func pane(
        _ rows: [NSView],
        width: CGFloat,
        inset: CGFloat = AttributesControllerLayout.paneInset
    ) -> NSView {
        let rowWidth = width - 2 * AttributesControllerLayout.paneInset
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(
            top: inset,
            left: inset,
            bottom: inset,
            right: max(0, width - inset - rowWidth)
        )
        stack.translatesAutoresizingMaskIntoConstraints = false

        // The document view takes its height from the stack, so the scroll view knows how much
        // content there is; the width is pinned so nothing stretches horizontally. It must be
        // **flipped**: an ordinary `NSView` document is bottom-origin, which puts the first row at
        // the bottom of the clip view and everything above it out of sight — the tab comes up
        // blank, which is exactly what the first attempt did.
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(equalToConstant: width)
        ])

        // Following focus, so Tab onto a row below the fold brings it into sight.
        let scrollView = FocusFollowingScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.documentView = document
        // A document view under Auto Layout is not positioned by the scroll view — it has to be
        // pinned to the clip view itself, or it keeps whatever frame it was born with.
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor)
        ])
        // Weak, so it gives way before anything that sizes the pane: a stronger pull on the rows made the
        // server panel's pane wider than the panel instead.
        let leading = stack.leadingAnchor.constraint(equalTo: document.leadingAnchor)
        leading.priority = .init(100)
        scrollView.constrain(
            underFloatingBar: [stack.leadingAnchor.constraint(equalTo: document.leadingAnchor)],
            besideBar: [
                leading,
                stack.leadingAnchor.constraint(
                    lessThanOrEqualTo: scrollView.contentView.trailingAnchor,
                    constant: -(inset + rowWidth + AttributesControllerLayout.scrollBarGap)
                )
            ]
        )
        return scrollView
    }

    private static func row(
        _ views: [NSView],
        alignment: NSLayoutConstraint.Attribute = .firstBaseline
    ) -> NSView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = alignment
        stack.spacing = 8
        stack.widthAnchor.constraint(
            equalToConstant: AttributesControllerLayout.noteWidth
        ).isActive = true
        return stack
    }
}

/// A top-origin container, so a scroll view's document lays its content out from the top down.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// Shared widths, kept in one place so the rows, notes and separators line up with each other and
/// with the tab view they sit in.
///
/// Nonisolated on purpose: `AttributeRow`'s builders are reached from the tabs' construction, and a
/// `@MainActor` constant cannot be read from a nonisolated default value.
enum AttributesControllerLayout {
    /// The sheet's outer width.
    static let sheetWidth: CGFloat = 620
    /// The sheet's outer height. Sized so the densest tab fits without scrolling in English; a longer
    /// translation scrolls rather than compressing, which is the point of
    /// ``AttributeRow/pane(_:width:)`` being a scroll view.
    ///
    /// Sharing took that title from Permissions when the ACL editor landed: a list, its buttons, and
    /// a 12- or 13-row rights matrix under it. **The scroll view is the fix and this is the comfort**
    /// — measured live at 540, the last row of each column and the order footnote sat below the fold,
    /// reachable but not visible. Raising the height alone would be the trap NOTES.md names (fixed in
    /// English, back again in a longer language); the pane scrolls either way.
    static let sheetHeight: CGFloat = 620
    /// The width every tab's content is pinned to inside it.
    static let contentWidth: CGFloat = 580
    /// The margin a pane keeps around its rows.
    static let paneInset: CGFloat = 16
    /// What is left between the rows and a scroll bar that takes room: enough for a focus ring.
    static let scrollBarGap: CGFloat = 4
    /// The usable width inside a tab, after the pane's own insets.
    static let noteWidth: CGFloat = contentWidth - 2 * paneInset
    /// The minimum height a tab's content area gets.
    static let tabHeight: CGFloat = 380
    /// The height of a table inside a tab (ACL entries, extended attributes).
    static let tableHeight: CGFloat = 250
    /// The ACL list is shorter than a plain table: it shares its tab with the per-entry editor below
    /// it, and a list nobody can see the rights of is not the trade to make. The pane scrolls, so a
    /// long list is reachable and a long translation cannot crush the rows.
    static let aclTableHeight: CGFloat = 120
    /// The Video tab's track list, under up to seven rows of facts: five two-line rows show without
    /// scrolling, which a film with a picture, two sounds and two subtitles needs.
    static let mediaTableHeight: CGFloat = 200
    /// What the "Apply to enclosed items" footer row adds to the sheet, when a folder is involved.
    /// The sheet grows by it rather than the tabs shrinking — an `NSStackView` that cannot fit its
    /// arranged views compresses them, which is how a whole checkbox row once vanished from the
    /// Permissions tab with nothing logged (docs/NOTES.md).
    static let recursiveRowHeight: CGFloat = 34
}
