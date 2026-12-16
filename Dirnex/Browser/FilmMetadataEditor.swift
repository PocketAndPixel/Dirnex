import AppKit
import DirnexCore

/// What the Video tab lets a person change in a Matroska or WebM film (PLAN.md §M46 ▸ Slice 4): the
/// title above the facts, and under the track list the selected track's name, language and flags.
///
/// It keeps the edit as a ``MatroskaMetadata`` beside the one read, and the sheet's one Save writes it
/// (``AttributesController+FilmSave``). A row of the list shows its track as edited, so the list stays
/// the summary of what Save will write.
@MainActor
final class FilmMetadataEditor: NSObject, NSTextFieldDelegate {
    /// The film, a path on this disk.
    let path: String
    /// The film as it was when the tab read it, which the save checks it against.
    let witness: ArchiveUndoWitness?
    let original: MatroskaMetadata
    private(set) var working: MatroskaMetadata
    let table: MediaTrackTableController
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?

    let titleField = NSTextField.singleLine()
    let nameField = NSTextField.singleLine()
    let languageField = NSTextField.singleLine()
    private let languageName = NSTextField(labelWithString: "")
    private(set) var flagBoxes: [NSButton] = []
    private var selected: Int?

    /// The flags a track carries, in the order the boxes show them.
    private static let flags: [WritableKeyPath<MatroskaMetadata.Track, Bool>] = [
        \.isDefault, \.isForced, \.isCommentary, \.isHearingImpaired
    ]

    init(
        path: String,
        witness: ArchiveUndoWitness?,
        metadata: MatroskaMetadata,
        table: MediaTrackTableController
    ) {
        self.path = path
        self.witness = witness
        original = metadata
        working = metadata
        self.table = table
        super.init()
    }

    /// Whether Save has something of the film's to write.
    var hasChanges: Bool {
        working.normalized != original.normalized
    }

    /// Whether every language the panel changed is a tag, which Save needs before it writes. One the
    /// file already had is left to stand, so an odd one in the file blocks no other change.
    var isValid: Bool {
        zip(working.tracks, original.tracks).allSatisfy { edit, read in
            edit.language == read.language || MatroskaLanguage.canonicalTag(edit.language) != nil
        }
    }

    // MARK: - Rows

    /// The title row, the first of the tab.
    func makeTitleRow() -> NSView {
        titleField.stringValue = original.title ?? ""
        titleField.placeholderString = String(
            localized: "No title",
            comment: "Get Info's Video tab: placeholder of the title field, for a film that names none."
        )
        titleField.delegate = self
        titleField.setAccessibilityLabel(Self.titleCaption)
        return AttributeRow.make(label: Self.titleCaption, control: titleField)
    }

    /// The rows under the track list: the selected track's name, language and flags.
    func makeTrackRows() -> [NSView] {
        nameField.placeholderString = String(
            localized: "No name",
            comment: "Get Info's Video tab: placeholder of a track's name field, for a track that has none."
        )
        nameField.delegate = self
        let nameCaption = String(
            localized: "Track name:",
            comment: "Get Info's Video tab: the selected track's name, \"Director's commentary\"."
        )
        nameField.setAccessibilityLabel(nameCaption)

        languageField.delegate = self
        languageField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let languageCaption = String(
            localized: "Language:",
            comment: "Get Info's Video tab: the selected track's language, as a tag like \"fr-CA\"."
        )
        languageField.setAccessibilityLabel(languageCaption)
        languageName.textColor = .secondaryLabelColor
        languageName.lineBreakMode = .byTruncatingTail
        languageName.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let language = NSStackView(views: [languageField, languageName])
        language.orientation = .horizontal
        language.alignment = .firstBaseline
        language.spacing = 8

        flagBoxes = Self.flagTitles.map { title in
            NSButton(checkboxWithTitle: title, target: self, action: #selector(flagChanged(_:)))
        }
        let flags = NSStackView(views: [
            Self.flagRow(Array(flagBoxes[0..<2])),
            Self.flagRow(Array(flagBoxes[2..<4]))
        ])
        flags.orientation = .vertical
        flags.alignment = .leading
        flags.spacing = 6

        table.allowsSelection = true
        table.tableView.allowsEmptySelection = false
        table.onSelect = { [weak self] row in self?.select(row) }
        if !working.tracks.isEmpty {
            table.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        select(working.tracks.isEmpty ? nil : 0)

        return [
            AttributeRow.make(label: nameCaption, control: nameField),
            AttributeRow.make(label: languageCaption, control: language),
            AttributeRow.make(
                label: String(
                    localized: "Marked as:",
                    comment: "Get Info's Video tab: caption of the selected track's flags, Default and Forced."
                ),
                view: flags
            )
        ]
    }

    private static var titleCaption: String {
        String(
            localized: "Title:",
            comment: "Get Info's Video, Audio and Image tabs: the title the file gives itself."
        )
    }

    /// The boxes' titles: the words the list's details already use for the same flags.
    private static var flagTitles: [String] {
        [
            String(
                localized: "Default",
                comment: "Get Info's Video tab: the track a player picks unless told otherwise."
            ),
            String(
                localized: "Forced",
                comment: "Get Info's Video tab: subtitles shown whatever the viewer chose (signs, foreign lines)."
            ),
            String(
                localized: "Commentary",
                comment: "Get Info's Video tab: a sound track of people talking over the film."
            ),
            String(
                localized: "For the hard of hearing",
                comment: "Get Info's Video tab: subtitles that also describe sounds (SDH)."
            )
        ]
    }

    private static func flagRow(_ boxes: [NSButton]) -> NSStackView {
        let row = NSStackView(views: boxes)
        row.orientation = .horizontal
        row.spacing = 16
        return row
    }

    // MARK: - Editing

    /// Shows the track in `row` in the fields under the list, or empties and disables them.
    private func select(_ row: Int?) {
        selected = row.flatMap { working.tracks.indices.contains($0) ? $0 : nil }
        let track = selected.map { working.tracks[$0] }
        nameField.stringValue = track?.name ?? ""
        languageField.stringValue = track?.language ?? ""
        for (box, flag) in zip(flagBoxes, Self.flags) {
            box.state = track?[keyPath: flag] == true ? .on : .off
        }
        for control in [nameField, languageField] + flagBoxes {
            control.isEnabled = track != nil
        }
        showLanguageName()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === titleField {
            working.title = titleField.stringValue
        } else if let row = selected {
            if field === nameField {
                working.tracks[row].name = nameField.stringValue
            } else if field === languageField {
                let typed = languageField.stringValue
                working.tracks[row].language = typed.isEmpty ? "und" : MatroskaLanguage.canonicalTag(
                    typed
                ) ?? typed
                showLanguageName()
            }
            showTrack(row)
        }
        onChange?()
    }

    @objc private func flagChanged(_ sender: NSButton) {
        guard let row = selected, let index = flagBoxes.firstIndex(of: sender) else { return }
        working.tracks[row][keyPath: Self.flags[index]] = sender.state == .on
        showTrack(row)
        onChange?()
    }

    /// Puts the edited track into its row of the list.
    private func showTrack(_ row: Int) {
        guard table.tracks.indices.contains(row) else { return }
        let edit = working.tracks[row]
        var track = table.tracks[row]
        track.name = edit.name?.isEmpty == true ? nil : edit.name
        // A tag the field calls invalid is not named in the row either, though Foundation would name
        // some ("fr_CA"); what the file already held is shown as it was read.
        let isTag = MatroskaLanguage.canonicalTag(edit.language) != nil
            || edit.language == original.tracks[row].language
        track.language = isTag && MediaLanguage.primary(edit.language) != nil ? edit.language : nil
        track.isDefault = edit.isDefault
        track.isForced = edit.isForced
        track.isCommentary = edit.isCommentary
        track.isHearingImpaired = edit.isHearingImpaired
        table.update(track, at: row)
    }

    /// The selected track's language in words beside its tag, or a warning when the tag is not one.
    private func showLanguageName() {
        guard let row = selected else {
            languageName.stringValue = ""
            return
        }
        let tag = working.tracks[row].language
        if MatroskaLanguage.canonicalTag(tag) == nil, tag != original.tracks[row].language {
            languageName.stringValue = String(
                localized: "Not a language tag, like “en” or “fr-CA”",
                comment: "Get Info's Video tab: beside a track's language field holding something that is not a tag."
            )
            languageName.textColor = .systemOrange
        } else {
            languageName.stringValue = Self.languageName(tag)
            languageName.textColor = .secondaryLabelColor
        }
    }

    /// "French (Canada)" for "fr-CA", in the language the app runs in.
    static func languageName(_ tag: String, in locale: Locale = .current) -> String {
        guard let name = locale.localizedString(forIdentifier: tag) else { return "" }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}
