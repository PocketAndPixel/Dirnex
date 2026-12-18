import AppKit
import DirnexCore

/// What the Video tab lets a person change in a Matroska, WebM, MP4 or MOV film (PLAN.md §M46 ▸ Slices 4
/// and 7): the title above the facts, and under the track list the selected track's name, language and
/// flags: a Matroska track's four, an MP4 track's Enabled.
///
/// It keeps the edit as ``FilmFields`` beside the ones read, and the sheet's one Save writes it
/// (``AttributesController+FilmSave``). A row of the list shows its track as edited, so the list stays
/// the summary of what Save will write.
@MainActor
final class FilmMetadataEditor: NSObject, NSTextFieldDelegate {
    /// The film, a path on this disk.
    let path: String
    /// The film as it was when the tab read it, which the save checks it against.
    let witness: ArchiveUndoWitness?
    let original: FilmFields
    private(set) var working: FilmFields
    let table: MediaTrackTableController
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?

    let titleField = NSTextField.singleLine()
    let nameField = NSTextField.singleLine()
    let languageField = NSTextField.singleLine()
    private let languageName = NSTextField(labelWithString: "")
    private(set) var flagBoxes: [NSButton] = []
    private var selected: Int?

    init(
        path: String,
        witness: ArchiveUndoWitness?,
        metadata: FilmFields,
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
        (0..<working.trackCount).allSatisfy { row in
            // An MP4 track with no language keeps what it has, so nothing is not a wrong one.
            let edit = working.language(at: row)
            let isTag = edit.map { MatroskaLanguage.canonicalTag($0) != nil } ?? true
            return isTag || edit == original.language(at: row)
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

        flagBoxes = Self.flagTitles(of: original).map { title in
            NSButton(checkboxWithTitle: title, target: self, action: #selector(flagChanged(_:)))
        }
        // Two to a row: Matroska's four as two pairs, an MP4's one alone.
        let flags = NSStackView(views: stride(from: 0, to: flagBoxes.count, by: 2).map { start in
            Self.flagRow(Array(flagBoxes[start..<min(start + 2, flagBoxes.count)]))
        })
        flags.orientation = .vertical
        flags.alignment = .leading
        flags.spacing = 6

        table.allowsSelection = true
        table.tableView.allowsEmptySelection = false
        table.onSelect = { [weak self] row in self?.select(row) }
        if working.trackCount > 0 {
            table.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        select(working.trackCount == 0 ? nil : 0)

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
            comment: "Get Info's Video, Audio, Image and PDF tabs: the title the file gives itself."
        )
    }

    /// The boxes' titles: the words the list's details already use for the same flags, and an MP4's
    /// Enabled, which the details give as Disabled when it is off.
    private static func flagTitles(of fields: FilmFields) -> [String] {
        if case .mp4 = fields {
            return [String(
                localized: "Enabled",
                comment: "Get Info's Video tab: checkbox for an MP4 track a player plays, rather than skips."
            )]
        }
        return [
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
        selected = row.flatMap { (0..<working.trackCount).contains($0) ? $0 : nil }
        nameField.stringValue = selected.flatMap(working.name(at:)) ?? ""
        languageField.stringValue = selected.flatMap(working.language(at:)) ?? ""
        let flags = selected.map(working.flags(at:)) ?? []
        for (index, box) in flagBoxes.enumerated() {
            box.state = flags.indices.contains(index) && flags[index] ? .on : .off
        }
        for control in [nameField, languageField] + flagBoxes {
            control.isEnabled = selected != nil
        }
        showLanguageName()
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === titleField {
            working.title = titleField.stringValue
        } else if let row = selected {
            if field === nameField {
                working.setName(nameField.stringValue, at: row)
            } else if field === languageField {
                working.setLanguage(typed: languageField.stringValue, at: row)
                showLanguageName()
            }
            showTrack(row)
        }
        onChange?()
    }

    @objc private func flagChanged(_ sender: NSButton) {
        guard let row = selected, let index = flagBoxes.firstIndex(of: sender) else { return }
        working.setFlag(index, to: sender.state == .on, at: row)
        showTrack(row)
        onChange?()
    }

    /// Puts the edited track into its row of the list.
    private func showTrack(_ row: Int) {
        guard table.tracks.indices.contains(row) else { return }
        var track = working.flagged(table.tracks[row], at: row)
        let name = working.name(at: row)
        track.name = name?.isEmpty == true ? nil : name
        // A tag the field calls invalid is not named in the row either, though Foundation would name
        // some ("fr_CA"); what the file already held is shown as it was read.
        let language = working.language(at: row)
        let isTag = language.map { MatroskaLanguage.canonicalTag($0) != nil } == true
            || language == original.language(at: row)
        track.language = isTag && MediaLanguage.primary(language) != nil ? language : nil
        table.update(track, at: row)
    }

    /// The selected track's language in words beside its tag, or a warning when the tag is not one.
    private func showLanguageName() {
        guard let row = selected, let tag = working.language(at: row) else {
            languageName.stringValue = ""
            return
        }
        if MatroskaLanguage.canonicalTag(tag) == nil, tag != original.language(at: row) {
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
