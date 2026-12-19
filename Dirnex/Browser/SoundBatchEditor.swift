import AppKit
import DirnexCore

/// The Audio tab of Get Info for several items (PLAN.md §M46 ▸ Slice 8): the tags songs share, each set
/// on every song or left as each song has it.
///
/// **A checkbox before each field says whether it is set**, as the General tab's Change boxes do for a
/// date: a field the songs hold different values in shows "Mixed" and no text, so an empty field cannot
/// mean "leave it" and "clear it" at once. Ticked, the field's text goes to every song, and an empty one
/// clears the tag; unticked, each song keeps its own. Typing in a field ticks its box, and unticking it
/// puts the field back as it read.
///
/// The title and the track number are each song's own and not offered. A track count goes only where a
/// song has a number, which ID3 and MP4 need (``SoundBatchEdit``). The disc's number and count are one
/// row, set together.
///
/// **The cover is a row of its own** (Slice 10, ``SoundBatchEditor+Cover``), ticked by a picture taken or
/// by Remove Cover rather than by typing.
@MainActor
final class SoundBatchEditor: NSObject, NSTextFieldDelegate {
    /// One row: its box, the fields it sets, and the controls that hold their values.
    enum Row: CaseIterable {
        case artist, album, albumArtist, trackCount, disc, date, genre, composer, comment

        var fields: Set<SoundBatchEdit.Field> {
            switch self {
            case .artist: [.artist]
            case .album: [.album]
            case .albumArtist: [.albumArtist]
            case .trackCount: [.trackCount]
            case .disc: [.discNumber, .discCount]
            case .date: [.date]
            case .genre: [.genre]
            case .composer: [.composer]
            case .comment: [.comment]
            }
        }
    }

    let summary: SoundBatchSummary
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?

    let artistField = NSTextField.singleLine()
    let albumField = NSTextField.singleLine()
    let albumArtistField = NSTextField.singleLine()
    let trackCountField = SoundBatchEditor.numberField()
    let discField = SoundBatchEditor.numberField()
    let discCountField = SoundBatchEditor.numberField()
    let dateField = NSTextField.singleLine()
    let genreField = NSTextField.singleLine()
    let composerField = NSTextField.singleLine()
    let commentView = CaptionTextView()
    let discNote = SoundBatchEditor.note()
    let dateNote = SoundBatchEditor.note()
    let trackCountNote = SoundBatchEditor.note()
    private(set) var boxes: [Row: NSButton] = [:]
    /// The cover's square and buttons, and the box that says it is set.
    let cover: SoundCoverEditor
    let coverBox = NSButton(checkboxWithTitle: "", target: nil, action: nil)

    /// `folder` is where Choose Picture… opens, the first song's.
    init(summary: SoundBatchSummary, folder: URL? = nil) {
        self.summary = summary
        cover = SoundCoverEditor(
            side: 80,
            original: nil,
            originalPlaceholder: SoundCoverText.eachSongsOwn,
            afterRemoval: nil,
            removedPlaceholder: SoundCoverText.eachRemoved,
            canRemoveOriginal: true,
            folder: folder
        )
        super.init()
        setUpCover()
    }

    // MARK: - The edit

    /// The edit the ticked rows make, an empty one while a ticked row holds what the tags cannot.
    var edit: SoundBatchEdit {
        guard isValid else { return SoundBatchEdit() }
        var fields: Set<SoundBatchEdit.Field> = []
        for row in Row.allCases where isTicked(row) { fields.formUnion(row.fields) }
        return SoundBatchEdit(
            fields: fields,
            values: values,
            cover: coverBox.state == .on ? cover.edit : nil
        )
    }

    /// What every field holds, ticked or not.
    var values: SoundMetadata {
        SoundMetadata(
            artist: artistField.stringValue,
            album: albumField.stringValue,
            albumArtist: albumArtistField.stringValue,
            trackCount: SoundMetadataEditor.number(trackCountField.stringValue),
            discNumber: SoundMetadataEditor.number(discField.stringValue),
            discCount: SoundMetadataEditor.number(discCountField.stringValue),
            date: dateField.stringValue,
            genre: genreField.stringValue,
            composer: composerField.stringValue,
            comment: commentView.string
        )
    }

    /// Whether every ticked row holds a value the tags keep: whole numbers, a disc count with its number,
    /// and a year or a whole date.
    var isValid: Bool {
        trackCountProblem == nil && discProblem == nil && dateIsValid
    }

    func isTicked(_ row: Row) -> Bool {
        boxes[row]?.state == .on
    }

    var trackCountProblem: SoundMetadataEditor.PositionProblem? {
        guard isTicked(.trackCount) else { return nil }
        let text = trackCountField.stringValue.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || SoundMetadataEditor.number(text) != nil ? nil : .notNumber
    }

    var discProblem: SoundMetadataEditor.PositionProblem? {
        guard isTicked(.disc) else { return nil }
        return SoundMetadataEditor.problem(
            discField.stringValue,
            discCountField.stringValue,
            original: (nil, nil)
        )
    }

    var dateIsValid: Bool {
        guard isTicked(.date) else { return true }
        let text = dateField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if case .same(text) = summary.value(of: .date) { return true }
        return text.isEmpty || SoundMetadataEditor.isDate(text)
    }

    // MARK: - Rows

    /// One row per shared tag, in the order the single song's tab lists them, and the note on the boxes.
    func makeRows() -> [NSView] {
        let comment = MultiLineField(commentView)
        comment.heightAnchor.constraint(equalToConstant: 44).isActive = true
        commentView.isRichText = false
        commentView.allowsUndo = true
        commentView.font = .systemFont(ofSize: NSFont.systemFontSize)
        commentView.setAccessibilityLabel(SoundDetailsText.commentLabel)
        commentView.onChange = { [weak self] in self?.edited(.comment) }
        dateField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        showValues(of: Row.allCases)
        showNotes()

        let slash = NSTextField(labelWithString: "/")
        slash.textColor = .secondaryLabelColor
        let rows: [(row: Row, controls: [NSView])] = [
            (.artist, [artistField]),
            (.album, [albumField]),
            (.albumArtist, [albumArtistField]),
            (.trackCount, [trackCountField, trackCountNote]),
            (.disc, [discField, slash, discCountField, discNote]),
            (.date, [dateField, dateNote]),
            (.genre, [genreField]),
            (.composer, [composerField]),
            (.comment, [comment])
        ]
        var views: [NSView] = [makeCoverRow()]
        views += rows.map { row, controls in
            let label = Self.label(of: row)
            let box = NSButton(
                checkboxWithTitle: "",
                target: self,
                action: #selector(boxChanged(_:))
            )
            box.setAccessibilityLabel(label)
            boxes[row] = box
            for control in controls {
                guard let field = control as? NSTextField, field.isEditable else { continue }
                field.delegate = self
                field.setAccessibilityLabel(label)
            }
            let line = NSStackView(views: [box] + controls)
            line.orientation = .horizontal
            line.alignment = row == .comment ? .top : .firstBaseline
            line.spacing = 6
            return AttributeRow.make(label: label, control: line)
        }
        views.append(AttributeRow.note(MetadataBatchText.songsNote))
        return views
    }

    /// Puts each of `rows`' fields back as the songs have it: their one value, or nothing and "Mixed".
    private func showValues(of rows: [Row]) {
        for row in rows {
            switch row {
            case .artist: show(.artist, in: artistField)
            case .album: show(.album, in: albumField)
            case .albumArtist: show(.albumArtist, in: albumArtistField)
            case .trackCount: show(.trackCount, in: trackCountField)
            case .disc:
                show(.discNumber, in: discField)
                show(.discCount, in: discCountField)
            case .date: show(.date, in: dateField)
            case .genre: show(.genre, in: genreField)
            case .composer: show(.composer, in: composerField)
            case .comment:
                switch summary.value(of: .comment) {
                case let .same(text):
                    commentView.string = text ?? ""
                    commentView.placeholder = nil
                case .mixed:
                    commentView.string = ""
                    commentView.placeholder = MetadataBatchText.mixed
                }
            }
        }
    }

    private func show(_ field: SoundBatchEdit.Field, in control: NSTextField) {
        switch summary.value(of: field) {
        case let .same(text):
            control.stringValue = text ?? ""
            control.placeholderString = nil
        case .mixed:
            control.stringValue = ""
            control.placeholderString = MetadataBatchText.mixed
        }
    }

    // MARK: - Editing

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, let row = row(of: field) else { return }
        edited(row)
    }

    private func row(of field: NSTextField) -> Row? {
        Row.allCases.first { fields(of: $0).contains(field) }
    }

    /// The fields `row` sets; the comment's view is not a field.
    private func fields(of row: Row) -> [NSTextField] {
        switch row {
        case .artist: [artistField]
        case .album: [albumField]
        case .albumArtist: [albumArtistField]
        case .trackCount: [trackCountField]
        case .disc: [discField, discCountField]
        case .date: [dateField]
        case .genre: [genreField]
        case .composer: [composerField]
        case .comment: []
        }
    }

    /// A ticked row's empty field clears the tag, so it no longer says "Mixed".
    private func dropPlaceholder(of row: Row) {
        for field in fields(of: row) {
            field.placeholderString = nil
        }
        if row == .comment { commentView.placeholder = nil }
    }

    /// Typing in `row`'s field ticks its box.
    private func edited(_ row: Row) {
        boxes[row]?.state = .on
        dropPlaceholder(of: row)
        showNotes()
        onChange?()
    }

    /// A box ticked drops its field's "Mixed"; unticked, it puts the field back as the songs have it.
    @objc func boxChanged(_ sender: NSButton) {
        if let row = boxes.first(where: { $0.value === sender })?.key {
            if sender.state == .off { showValues(of: [row]) } else { dropPlaceholder(of: row) }
        }
        showNotes()
        onChange?()
    }

    private func showNotes() {
        show(discProblem, in: discNote)
        if let problem = trackCountProblem {
            show(problem, in: trackCountNote)
        } else {
            trackCountNote.stringValue = MetadataBatchText.trackCountHint
            trackCountNote.textColor = .secondaryLabelColor
        }
        dateNote.stringValue = SoundMetadataEditor.dateHint
        dateNote.textColor = dateIsValid ? .secondaryLabelColor : .systemOrange
    }

    private func show(_ problem: SoundMetadataEditor.PositionProblem?, in note: NSTextField) {
        note.textColor = .systemOrange
        switch problem {
        case .notNumber:
            note.stringValue = MetadataBatchText.wholeNumbers
        case .countWithoutNumber:
            note.stringValue = String(
                localized: "A count needs a number",
                comment: "Get Info's Audio tab, beside a track or a disc with a count (\"/ 12\") and no number."
            )
        case nil:
            note.stringValue = ""
        }
    }
}

/// The rows' labels and the controls they are built from.
extension SoundBatchEditor {
    private static func label(of row: Row) -> String {
        switch row {
        case .artist: SoundDetailsText.artistLabel
        case .album: SoundDetailsText.albumLabel
        case .albumArtist: SoundDetailsText.albumArtistLabel
        case .trackCount: MetadataBatchText.trackCountLabel
        case .disc: SoundDetailsText.discLabel
        case .date: SoundDetailsText.dateLabel
        case .genre: SoundDetailsText.genreLabel
        case .composer: SoundDetailsText.composerLabel
        case .comment: SoundDetailsText.commentLabel
        }
    }

    /// A field for a number of up to five digits, which a track or a disc never passes.
    private static func numberField() -> NSTextField {
        let field = NSTextField.singleLine()
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 52).isActive = true
        return field
    }

    private static func note() -> NSTextField {
        let note = NSTextField(labelWithString: "")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return note
    }
}
