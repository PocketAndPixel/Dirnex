import AppKit
import DirnexCore

/// The Image tab of Get Info for several items (PLAN.md §M46 ▸ Slice 8): the date taken of every photo
/// moved by one amount, their zone set or left, and their place set, taken away or left.
///
/// **The shift and the earliest photo's new date are one value shown twice** (Oleg, 2026-12-17): the
/// fields say how far, earlier or later, in days, hours, minutes and seconds, and the picker shows where
/// that puts the earliest photo. Changing either sets the other. The picker shows the camera's clock as
/// written, in no zone, as the single photo's tab does; a new zone keeps each photo's clock, so it does
/// not move the picker. A photo with no date taken keeps none.
///
/// Nothing is written until Save, and then by a queued job (``MetadataBatchJob``): this only builds the
/// edit.
@MainActor
final class PhotoBatchEditor: NSObject, NSTextFieldDelegate {
    let summary: PhotoBatchSummary
    /// The names of the photos with the earliest and the latest date, for a shift that goes too far.
    let earliestName: String?
    let latestName: String?
    /// Hears every change, for Save's state.
    var onChange: (() -> Void)?

    let directionPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let dayField = PhotoBatchEditor.numberField()
    let hourField = PhotoBatchEditor.numberField()
    let minuteField = PhotoBatchEditor.numberField()
    let secondField = PhotoBatchEditor.numberField()
    let earliestPicker = NSDatePicker()
    let zonePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let shiftNote = PhotoBatchEditor.note()
    let placePopup = NSPopUpButton(frame: .zero, pullsDown: false)
    let placeField = NSTextField.singleLine()
    let placeNote = PhotoBatchEditor.note()

    /// The zone pop-up's item that leaves each photo's own zone, and the place pop-up's three.
    private static let keepTag = 1
    private enum PlaceChoice: Int { case keep, set, remove }

    init(summary: PhotoBatchSummary, earliestName: String?, latestName: String?) {
        self.summary = summary
        self.earliestName = earliestName
        self.latestName = latestName
        super.init()
    }

    // MARK: - The edit

    /// The shift in seconds as the fields have it, `nil` while one holds something not a whole number.
    var shift: Int? {
        var total = 0
        for (field, unit) in [
            (dayField, 86400),
            (hourField, 3600),
            (minuteField, 60),
            (secondField, 1)
        ] {
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            guard let value = SoundMetadataEditor.number(text) else { return nil }
            let (product, overflow) = value.multipliedReportingOverflow(by: unit)
            guard !overflow else { return nil }
            total += product
        }
        return directionPopup.indexOfSelectedItem == 1 ? -total : total
    }

    /// The zone the pop-up names.
    var zone: PhotoBatchEdit.Zone {
        guard let item = zonePopup.selectedItem, item.tag != Self.keepTag else { return .leave }
        return .set(item.representedObject as? Int)
    }

    /// The place the pop-up and the field name; `nil` while "Set to" has no place in the field.
    var place: PhotoBatchEdit.Place? {
        switch PlaceChoice(rawValue: placePopup.indexOfSelectedItem) ?? .keep {
        case .keep: .leave
        case .remove: .remove
        case .set: PhotoLocation(coordinates: placeText).map { .set($0) }
        }
    }

    /// The edit the tab's controls make, an empty one when they hold something it cannot write.
    var edit: PhotoBatchEdit {
        guard isValid, let shift, let place else { return PhotoBatchEdit() }
        return PhotoBatchEdit(shift: shift, zone: zone, place: place)
    }

    /// Whether the controls hold an edit that can be written: whole numbers, a shift that keeps the earliest
    /// and the latest photo inside the calendar, and a place where the pop-up says to set one.
    var isValid: Bool {
        shiftProblem == nil && place != nil
    }

    /// What is wrong with the shift, for the note beside it.
    var shiftProblem: String? {
        guard let shift else { return MetadataBatchText.wholeNumbers }
        let edit = PhotoBatchEdit(shift: shift, zone: zone)
        for (date, name) in [(summary.earliest, earliestName), (summary.latest, latestName)] {
            guard let date else { continue }
            if edit.applied(to: PhotoMetadata(dateTaken: date)) == nil {
                return MetadataBatchText.outOfRange(name: name ?? "")
            }
        }
        return nil
    }

    private var placeText: String {
        placeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Rows

    /// The date's rows where a photo has a date, the place's, and their notes.
    func makeRows() -> [NSView] {
        var rows: [NSView] = []
        if let earliest = summary.earliest, let latest = summary.latest {
            rows += makeDateRows(earliest: earliest, latest: latest)
        }
        if summary.undated > 0 {
            rows.append(AttributeRow.note(MetadataBatchText.undated(summary.undated)))
        }
        rows.append(AttributeRow.separator())
        rows += makePlaceRows()
        return rows
    }

    private func makeDateRows(earliest: PhotoDate, latest: PhotoDate) -> [NSView] {
        directionPopup.addItems(withTitles: [MetadataBatchText.later, MetadataBatchText.earlier])
        directionPopup.target = self
        directionPopup.action = #selector(shiftChanged(_:))
        directionPopup.setAccessibilityLabel(PhotoDetailsText.takenLabel)
        let units: [(NSTextField, String)] = [
            (dayField, MetadataBatchText.days),
            (hourField, MetadataBatchText.hours),
            (minuteField, MetadataBatchText.minutes),
            (secondField, MetadataBatchText.seconds)
        ]
        var shiftViews: [NSView] = [directionPopup]
        for (field, unit) in units {
            field.stringValue = "0"
            field.delegate = self
            field.setAccessibilityLabel(unit)
            let label = NSTextField(labelWithString: unit)
            label.textColor = .secondaryLabelColor
            shiftViews += [field, label]
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        earliestPicker.calendar = calendar
        earliestPicker.timeZone = .gmt
        earliestPicker.datePickerStyle = .textFieldAndStepper
        earliestPicker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        earliestPicker.dateValue = Self.clock(of: earliest) ?? earliest.date
        earliestPicker.target = self
        earliestPicker.action = #selector(pickerChanged(_:))
        earliestPicker.setAccessibilityLabel(MetadataBatchText.earliestLabel)

        zonePopup.addItem(withTitle: MetadataBatchText.keepEach)
        zonePopup.lastItem?.tag = Self.keepTag
        zonePopup.menu?.addItem(.separator())
        PhotoMetadataEditor.addZones(to: zonePopup, including: nil)
        zonePopup.selectItem(at: 0)
        zonePopup.target = self
        zonePopup.action = #selector(shiftChanged(_:))
        zonePopup.setAccessibilityLabel(MetadataBatchText.timeZoneLabel)

        showShiftNote()
        return [
            AttributeRow.make(label: PhotoDetailsText.takenLabel, control: Self.line(shiftViews)),
            AttributeRow.make(label: "", control: shiftNote),
            AttributeRow.make(label: MetadataBatchText.earliestLabel, control: earliestPicker),
            AttributeRow.make(label: MetadataBatchText.timeZoneLabel, control: zonePopup),
            AttributeRow.note(MetadataBatchText.range(
                earliest: PhotoDetailsText.date(earliest),
                latest: PhotoDetailsText.date(latest)
            ))
        ]
    }

    private func makePlaceRows() -> [NSView] {
        placePopup.addItems(withTitles: [
            MetadataBatchText.keepEach,
            MetadataBatchText.setTo,
            MetadataBatchText.removeFromEvery
        ])
        placePopup.target = self
        placePopup.action = #selector(placeChanged(_:))
        placePopup.setAccessibilityLabel(PhotoDetailsText.placeLabel)
        placePopup.setContentHuggingPriority(.required, for: .horizontal)
        placeField.placeholderString = String(
            localized: "Latitude, longitude",
            comment: "Get Info's Image tab: placeholder of the place field, which takes \"48.8582, 2.2945\"."
        )
        placeField.delegate = self
        placeField.isEnabled = false
        placeField.setAccessibilityLabel(PhotoDetailsText.placeLabel)
        showPlaceNote()
        var rows = [
            AttributeRow.make(
                label: PhotoDetailsText.placeLabel,
                control: Self.line([placePopup, placeField])
            ),
            AttributeRow.make(label: "", control: placeNote)
        ]
        if summary.placed > 0 {
            rows.append(AttributeRow.note(MetadataBatchText.placed(summary.placed)))
        }
        return rows
    }

    /// A field for a whole number, right-aligned, as wide as five digits.
    private static func numberField() -> NSTextField {
        let field = NSTextField.singleLine()
        field.alignment = .right
        field.widthAnchor.constraint(equalToConstant: 44).isActive = true
        return field
    }

    private static func note() -> NSTextField {
        let note = NSTextField(labelWithString: "")
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.lineBreakMode = .byTruncatingTail
        note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return note
    }

    private static func line(_ views: [NSView]) -> NSView {
        let line = NSStackView(views: views)
        line.orientation = .horizontal
        line.alignment = .firstBaseline
        line.spacing = 4
        return line
    }

    // MARK: - Editing

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        if field === placeField {
            showPlaceNote()
            onChange?()
        } else {
            shiftChanged(field)
        }
    }

    /// A field, the direction or the zone changed: the picker follows the shift.
    @objc func shiftChanged(_: Any?) {
        if let earliest = summary.earliest, let shift, let moved = earliest.shifted(by: shift),
           let clock = Self.clock(of: moved) {
            earliestPicker.dateValue = clock
        }
        showShiftNote()
        onChange?()
    }

    /// The picker changed: the shift follows it.
    @objc func pickerChanged(_: Any?) {
        guard let earliest = summary.earliest,
              let picked = pickedClock(offset: earliest.utcOffset) else { return }
        showShift(earliest.shift(to: picked))
        showShiftNote()
        onChange?()
    }

    @objc func placeChanged(_: Any?) {
        placeField.isEnabled = PlaceChoice(rawValue: placePopup.indexOfSelectedItem) == .set
        showPlaceNote()
        onChange?()
    }

    private func showShiftNote() {
        shiftNote.stringValue = shiftProblem ?? ""
        shiftNote.textColor = .systemOrange
    }

    /// The place the field names, in degrees, minutes and seconds, or what is wrong with it.
    private func showPlaceNote() {
        guard PlaceChoice(rawValue: placePopup.indexOfSelectedItem) == .set else {
            placeNote.stringValue = ""
            return
        }
        guard let location = PhotoLocation(coordinates: placeText) else {
            placeNote.stringValue = String(
                localized: "Not a place, like “48.8582, 2.2945”",
                comment: "Get Info's Image tab: under a place field holding something that is not coordinates."
            )
            placeNote.textColor = .systemOrange
            return
        }
        placeNote.stringValue = PhotoDetailsText.place(location)
        placeNote.textColor = .secondaryLabelColor
    }
}

/// The picker shows the earliest photo's clock as written, in GMT, and the fields the shift.
extension PhotoBatchEditor {
    // MARK: - The clock in the picker

    /// `date`'s clock as written, as a moment in UTC, which the picker shows in GMT.
    static func clock(of date: PhotoDate) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(
            era: 1, year: date.year, month: date.month, day: date.day,
            hour: date.hour ?? 0, minute: date.minute ?? 0, second: date.second ?? 0
        ))
    }

    /// The clock the picker shows, with `offset`.
    func pickedClock(offset: Int?) -> PhotoDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: earliestPicker.dateValue
        )
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return PhotoDate(
            year: year, month: month, day: day,
            hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0,
            utcOffset: offset
        )
    }

    /// Puts `seconds` in the fields, as the fewest days, hours, minutes and seconds, and its direction in
    /// the pop-up.
    func showShift(_ seconds: Int) {
        let size = seconds.magnitude
        directionPopup.selectItem(at: seconds < 0 ? 1 : 0)
        dayField.stringValue = String(size / 86400)
        hourField.stringValue = String(size % 86400 / 3600)
        minuteField.stringValue = String(size % 3600 / 60)
        secondField.stringValue = String(size % 60)
    }
}
