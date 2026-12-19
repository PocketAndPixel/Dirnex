import AppKit
import DirnexCore

/// What the Audio tab lets a person change in a FLAC, MP3 or M4A song (PLAN.md §M46 ▸ Slice 6): the tags
/// a player shows, since Slice 10 the cover (``SoundCoverEditor``), and since Slice 14 the tags with no row
/// of their own (``SoundOtherTagsEditor``). The copyright and the publisher stay rows, and the core leaves
/// them as the file has them.
///
/// It keeps the edit as a ``SoundMetadata`` beside the one read, and the sheet's one Save writes it
/// (``AttributesController+SoundSave``). A field nobody touched keeps its value as read, so the core
/// writes only the fields that changed.
///
/// **A track and a disc are two numbers**, the place and the count, each a whole number or nothing. A
/// count needs its number, since ID3 and MP4 keep a count only after one. **A date is a year or a whole
/// date** ("1999", "1999-12-31"), the two forms every tag holds exactly: an ID3v2.3 tag keeps a year of
/// four digits and the day apart. A value the file already had stands whatever its form, so an odd one
/// blocks no other change. Anything else is named in orange beside its field and turns Save off.
@MainActor
final class SoundMetadataEditor: NSObject, NSTextFieldDelegate {
    /// The song, a path on this disk.
    let path: String
    /// The song as it was when the tab read it, which the save checks it against.
    let witness: ArchiveUndoWitness?
    let original: SoundMetadata
    /// The edit so far. Set only by the editor's own fields.
    private(set) var working: SoundMetadata
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)? {
        didSet {
            cover?.onChange = onChange
            otherTags?.onChange = onChange
        }
    }

    /// The song's cover, which Save writes with the tags.
    var cover: SoundCoverEditor? {
        didSet { cover?.onChange = onChange }
    }

    /// The song's other tags, which Save writes with the rest. `nil` where the core writes none.
    var otherTags: SoundOtherTagsEditor? {
        didSet { otherTags?.onChange = onChange }
    }

    let titleField = NSTextField.singleLine()
    let artistField = NSTextField.singleLine()
    let albumField = NSTextField.singleLine()
    let albumArtistField = NSTextField.singleLine()
    let trackField = SoundMetadataEditor.numberField()
    let trackCountField = SoundMetadataEditor.numberField()
    let discField = SoundMetadataEditor.numberField()
    let discCountField = SoundMetadataEditor.numberField()
    let dateField = NSTextField.singleLine()
    let genreField = NSTextField.singleLine()
    let composerField = NSTextField.singleLine()
    let commentView = CaptionTextView()
    let trackNote = SoundMetadataEditor.note()
    let discNote = SoundMetadataEditor.note()
    let dateNote = SoundMetadataEditor.note()

    init(path: String, witness: ArchiveUndoWitness?, metadata: SoundMetadata) {
        self.path = path
        self.witness = witness
        original = metadata
        working = metadata
        super.init()
    }

    /// Whether Save has something of the song's to write.
    var hasChanges: Bool {
        working.normalized != original.normalized || cover?.edit != nil || otherTags?.hasChanges == true
    }

    /// Whether the edit can be written: both positions and the date in a form the tags hold, and every
    /// other tag under a name they take.
    var isValid: Bool {
        trackProblem == nil && discProblem == nil && dateIsValid && otherTags?.isValid != false
    }

    // MARK: - Rows

    /// The ten fields, in the order the read-only tab lists them.
    func makeRows() -> [NSView] {
        configure(titleField, text: original.title, label: SoundDetailsText.titleLabel)
        configure(artistField, text: original.artist, label: SoundDetailsText.artistLabel)
        configure(albumField, text: original.album, label: SoundDetailsText.albumLabel)
        configure(
            albumArtistField,
            text: original.albumArtist,
            label: SoundDetailsText.albumArtistLabel
        )
        configure(trackField, number: original.trackNumber, label: SoundDetailsText.trackLabel)
        configure(trackCountField, number: original.trackCount, label: Self.trackCountLabel)
        configure(discField, number: original.discNumber, label: SoundDetailsText.discLabel)
        configure(discCountField, number: original.discCount, label: Self.discCountLabel)
        configure(dateField, text: original.date, label: SoundDetailsText.dateLabel)
        configure(genreField, text: original.genre, label: SoundDetailsText.genreLabel)
        configure(composerField, text: original.composer, label: SoundDetailsText.composerLabel)
        dateField.widthAnchor.constraint(equalToConstant: 110).isActive = true

        commentView.string = original.comment ?? ""
        commentView.isRichText = false
        commentView.allowsUndo = true
        commentView.font = .systemFont(ofSize: NSFont.systemFontSize)
        commentView.setAccessibilityLabel(SoundDetailsText.commentLabel)
        commentView.onChange = { [weak self] in self?.commentChanged() }
        let comment = MultiLineField(commentView)
        comment.heightAnchor.constraint(equalToConstant: 56).isActive = true
        showNotes()

        return [
            AttributeRow.make(label: SoundDetailsText.titleLabel, control: titleField),
            AttributeRow.make(label: SoundDetailsText.artistLabel, control: artistField),
            AttributeRow.make(label: SoundDetailsText.albumLabel, control: albumField),
            AttributeRow.make(label: SoundDetailsText.albumArtistLabel, control: albumArtistField),
            AttributeRow.make(
                label: SoundDetailsText.trackLabel,
                control: Self.line([trackField, Self.slash(), trackCountField, trackNote])
            ),
            AttributeRow.make(
                label: SoundDetailsText.discLabel,
                control: Self.line([discField, Self.slash(), discCountField, discNote])
            ),
            AttributeRow.make(
                label: SoundDetailsText.dateLabel,
                control: Self.line([dateField, dateNote])
            ),
            AttributeRow.make(label: SoundDetailsText.genreLabel, control: genreField),
            AttributeRow.make(label: SoundDetailsText.composerLabel, control: composerField),
            AttributeRow.make(label: SoundDetailsText.commentLabel, view: comment)
        ]
    }

    private func configure(_ field: NSTextField, text: String?, label: String) {
        field.stringValue = text ?? ""
        field.delegate = self
        field.setAccessibilityLabel(label)
    }

    private func configure(_ field: NSTextField, number: Int?, label: String) {
        configure(field, text: number.map(String.init), label: label)
    }

    /// A field for a number of up to five digits, which a track or a disc never passes.
    private static func numberField() -> NSTextField {
        let field = NSTextField.singleLine()
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        return field
    }

    /// What a field says about its value: grey for a hint, orange for a problem.
    private static func note() -> NSTextField {
        let note = NSTextField(labelWithString: "")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return note
    }

    /// The stroke between a place and its count, as the read-only row writes "3 / 12".
    private static func slash() -> NSTextField {
        let slash = NSTextField(labelWithString: "/")
        slash.textColor = .secondaryLabelColor
        return slash
    }

    private static func line(_ views: [NSView]) -> NSView {
        let line = NSStackView(views: views)
        line.orientation = .horizontal
        line.alignment = .firstBaseline
        line.spacing = 6
        return line
    }

    // MARK: - Editing

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let text = field.stringValue
        switch field {
        case titleField: working.title = text
        case artistField: working.artist = text
        case albumField: working.album = text
        case albumArtistField: working.albumArtist = text
        case trackField: working.trackNumber = Self.number(text)
        case trackCountField: working.trackCount = Self.number(text)
        case discField: working.discNumber = Self.number(text)
        case discCountField: working.discCount = Self.number(text)
        case dateField: working.date = text
        case genreField: working.genre = text
        case composerField: working.composer = text
        default: return
        }
        showNotes()
        onChange?()
    }

    private func commentChanged() {
        working.comment = commentView.string
        onChange?()
    }

    // MARK: - Checking

    /// What is wrong with a track or a disc as the fields have it.
    enum PositionProblem: Equatable {
        /// A field holds text that is not a whole number.
        case notNumber
        /// A count with no number before it, which ID3 and MP4 cannot keep.
        case countWithoutNumber
    }

    var trackProblem: PositionProblem? {
        Self.problem(
            trackField.stringValue,
            trackCountField.stringValue,
            original: (original.normalized.trackNumber, original.normalized.trackCount)
        )
    }

    var discProblem: PositionProblem? {
        Self.problem(
            discField.stringValue,
            discCountField.stringValue,
            original: (original.normalized.discNumber, original.normalized.discCount)
        )
    }

    /// Whether the date field holds nothing, a year, a whole date, or the file's own value.
    var dateIsValid: Bool {
        let text = dateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text == original.normalized.date || Self.isDate(text)
    }

    /// The number a field holds, `nil` for none or for text that is not one.
    static func number(_ text: String) -> Int? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }

    /// The problem with a position whose fields hold `number` and `count`. One left as the file has it
    /// stands, a count alone among them.
    static func problem(
        _ number: String,
        _ count: String,
        original: (number: Int?, count: Int?)
    ) -> PositionProblem? {
        for text in [number, count] {
            let trimmed = text.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty, Self.number(trimmed) == nil { return .notNumber }
        }
        let place = Self.number(number).flatMap { $0 > 0 ? $0 : nil }
        let total = Self.number(count).flatMap { $0 > 0 ? $0 : nil }
        if total != nil, place == nil, place != original.number || total != original.count {
            return .countWithoutNumber
        }
        return nil
    }

    /// Whether `text` is a year ("1999") or a whole date ("1999-12-31") in digits.
    static func isDate(_ text: String) -> Bool {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else {
            return false
        }
        switch parts.count {
        case 1:
            return parts[0].count == 4
        case 3:
            guard parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
                  let month = Int(parts[1]), let day = Int(parts[2])
            else { return false }
            return (1...12).contains(month) && (1...31).contains(day)
        default:
            return false
        }
    }

    /// The notes beside the positions and the date, as the fields now are.
    private func showNotes() {
        show(trackProblem, in: trackNote)
        show(discProblem, in: discNote)
        dateNote.stringValue = Self.dateHint
        dateNote.textColor = dateIsValid ? .secondaryLabelColor : .systemOrange
    }

    private func show(_ problem: PositionProblem?, in note: NSTextField) {
        note.textColor = .systemOrange
        switch problem {
        case .notNumber:
            note.stringValue = String(
                localized: "Whole numbers only",
                comment: "Get Info's Audio tab, beside a track or a disc whose field holds text that is not a number."
            )
        case .countWithoutNumber:
            note.stringValue = String(
                localized: "A count needs a number",
                comment: "Get Info's Audio tab, beside a track or a disc with a count (\"/ 12\") and no number."
            )
        case nil:
            note.stringValue = ""
        }
    }

    // MARK: - Words

    static var dateHint: String {
        String(
            localized: "A year, or a date as 1999-12-31",
            comment: "Get Info's Audio tab, beside the date field: the two forms it takes. Keep the sample date."
        )
    }

    static var trackCountLabel: String {
        String(
            localized: "Track count",
            comment: "Get Info's Audio tab: VoiceOver's name for the field with the number of tracks on the disc."
        )
    }

    static var discCountLabel: String {
        String(
            localized: "Disc count",
            comment: "Get Info's Audio tab: VoiceOver's name for the field with the number of discs in the set."
        )
    }
}
