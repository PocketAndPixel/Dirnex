import AppKit
import DirnexCore

/// What the Image tab lets a person change in a photo (PLAN.md §M46 ▸ Slices 5 and 11): what they wrote
/// about it, and when and where it was taken. The camera, the lens and the exposure stay rows: they are
/// what the camera measured.
///
/// It keeps the edit as a ``PhotoMetadata`` beside the one read, and the sheet's one Save writes it
/// (``AttributesController+PhotoSave``). A field nobody touched leaves its value exactly as read, so an
/// edit of the caption writes the caption alone. The date taken and the place are in
/// ``PhotoMetadataEditor+When``.
@MainActor
final class PhotoMetadataEditor: NSObject, NSTokenFieldDelegate {
    /// The photo, a path on this disk.
    let path: String
    /// The photo as it was when the tab read it, which the save checks it against.
    let witness: ArchiveUndoWitness?
    /// The photo as ImageIO read it, every page of a TIFF in it.
    let details: PhotoDetails
    let original: PhotoMetadata
    /// The edit so far. Set only by the editor's own fields.
    var working: PhotoMetadata
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?
    /// Hears the place the field names, `nil` for none or for text that names none, for Show in Maps.
    var onPlaceChange: ((PhotoLocation?) -> Void)?

    let titleField = NSTextField.singleLine()
    let captionView = CaptionTextView()
    let keywordsField = NSTokenField()
    let ratingStars = NSLevelIndicator()
    let rejectedBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let creatorsField = NSTokenField()
    let copyrightField = NSTextField.singleLine()

    let dateBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let datePicker = NSDatePicker()
    let zonePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let placeField = NSTextField.singleLine()
    let placeNote = NSTextField(labelWithString: "")
    /// Whether the picker or the zone was changed, after which the picker's value is the date.
    var dateTouched = false
    /// Whether the place field names a place, or nothing.
    var placeIsValid = true
    /// Where the picker starts for a photo that names no date: the file's modification date.
    let fallbackDate: Date

    init(path: String, witness: ArchiveUndoWitness?, details: PhotoDetails, fallbackDate: Date) {
        self.path = path
        self.witness = witness
        self.details = details
        original = PhotoMetadata(details)
        working = original
        self.fallbackDate = fallbackDate
        super.init()
    }

    /// Whether Save has something of the photo's to write.
    var hasChanges: Bool {
        working.normalized != original.normalized
    }

    /// Whether the edit can be written: the place field names a place, or nothing.
    var isValid: Bool {
        placeIsValid
    }

    // MARK: - Rows

    /// Title, caption, keywords, rating, creator and copyright.
    func makeWordRows() -> [NSView] {
        configure(titleField, text: original.title, label: PhotoDetailsText.titleLabel)
        configure(copyrightField, text: original.copyright, label: PhotoDetailsText.copyrightLabel)
        configure(keywordsField, tokens: original.keywords, label: PhotoDetailsText.keywordsLabel)
        configure(creatorsField, tokens: original.creators, label: PhotoDetailsText.creatorLabel)

        captionView.string = original.caption ?? ""
        captionView.isRichText = false
        captionView.allowsUndo = true
        captionView.font = .systemFont(ofSize: NSFont.systemFontSize)
        captionView.setAccessibilityLabel(PhotoDetailsText.captionLabel)
        captionView.onChange = { [weak self] in self?.captionChanged() }
        let caption = MultiLineField(captionView)
        caption.heightAnchor.constraint(equalToConstant: 56).isActive = true

        return [
            AttributeRow.make(label: PhotoDetailsText.titleLabel, control: titleField),
            AttributeRow.make(label: PhotoDetailsText.captionLabel, view: caption),
            AttributeRow.make(label: PhotoDetailsText.keywordsLabel, control: keywordsField),
            AttributeRow.make(label: PhotoDetailsText.ratingLabel, control: makeRating()),
            AttributeRow.make(label: PhotoDetailsText.creatorLabel, control: creatorsField),
            AttributeRow.make(label: PhotoDetailsText.copyrightLabel, control: copyrightField)
        ]
    }

    private func configure(_ field: NSTextField, text: String?, label: String) {
        field.stringValue = text ?? ""
        field.delegate = self
        field.setAccessibilityLabel(label)
    }

    /// A token field kept to one line that scrolls, as a text field is: a wrapping one hides its second
    /// line in a field one line tall (docs/NOTES.md ▸ Text fields and text views).
    private func configure(_ field: NSTokenField, tokens: [String], label: String) {
        field.objectValue = tokens
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel(label)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    }

    /// Five stars to click, and a box for a photo rejected, which leaves the stars empty.
    private func makeRating() -> NSView {
        ratingStars.levelIndicatorStyle = .rating
        ratingStars.minValue = 0
        ratingStars.maxValue = 5
        ratingStars.isEditable = true
        ratingStars.target = self
        ratingStars.action = #selector(ratingChanged(_:))
        ratingStars.setAccessibilityLabel(PhotoDetailsText.ratingLabel)
        ratingStars.widthAnchor.constraint(equalToConstant: 80).isActive = true
        rejectedBox.title = PhotoDetailsText.rejectedWord
        rejectedBox.target = self
        rejectedBox.action = #selector(ratingChanged(_:))
        let rating = original.rating ?? 0
        rejectedBox.state = rating == -1 ? .on : .off
        ratingStars.integerValue = (1...5).contains(rating) ? rating : 0
        ratingStars.isEnabled = rating != -1
        let row = NSStackView(views: [ratingStars, rejectedBox])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 16
        return row
    }

    // MARK: - Editing

    func controlTextDidChange(_ notification: Notification) {
        textChanged(notification.object)
    }

    /// A token field turns what was typed into a token when the editing ends.
    func controlTextDidEndEditing(_ notification: Notification) {
        textChanged(notification.object)
    }

    private func textChanged(_ object: Any?) {
        guard let field = object as? NSTextField else { return }
        switch field {
        case titleField: working.title = titleField.stringValue
        case copyrightField: working.copyright = copyrightField.stringValue
        case keywordsField: working.keywords = Self.tokens(of: keywordsField)
        case creatorsField: working.creators = Self.tokens(of: creatorsField)
        case placeField: placeChanged()
        default: return
        }
        onChange?()
    }

    private func captionChanged() {
        working.caption = captionView.string
        onChange?()
    }

    @objc private func ratingChanged(_: Any?) {
        let rejected = rejectedBox.state == .on
        ratingStars.isEnabled = !rejected
        if rejected { ratingStars.integerValue = 0 }
        let stars = ratingStars.integerValue
        working.rating = rejected ? -1 : (stars > 0 ? stars : nil)
        onChange?()
    }

    /// The words in a token field, the one being typed among them.
    static func tokens(of field: NSTokenField) -> [String] {
        let objects = field.objectValue as? [Any] ?? []
        return objects.compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// The Image tab's caption and the Audio tab's comment: drawn as a field is (``MultiLineField``), telling
/// its editor of each edit, and leaving Tab to move to the next field, as every other field of the tab
/// does.
final class CaptionTextView: MultiLineTextView {
    var onChange: (() -> Void)?

    /// Grey text shown while the view is empty, as a field's placeholder is: "Mixed" where the songs'
    /// comments differ. A text view has no public one.
    var placeholder: String? {
        didSet {
            setAccessibilityPlaceholderValue(placeholder)
            needsDisplay = true
        }
    }

    override var string: String {
        didSet { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, let placeholder else { return }
        let origin = NSPoint(
            x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0),
            y: textContainerOrigin.y
        )
        placeholder.draw(at: origin, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize),
            .foregroundColor: NSColor.placeholderTextColor
        ])
    }

    override func insertTab(_: Any?) {
        window?.selectNextKeyView(self)
    }

    override func insertBacktab(_: Any?) {
        window?.selectPreviousKeyView(self)
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        onChange?()
    }
}
