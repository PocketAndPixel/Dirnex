import AppKit
import DirnexCore

/// The Image tab's date taken and place (PLAN.md §M46 ▸ Slice 5).
///
/// **The date is the camera's clock, with its zone where the file has one.** The picker shows the clock
/// as written, in the zone the pop-up names, and a new zone keeps the clock and changes the moment, as
/// a camera set to the wrong zone needs. A box takes the date away or gives one to a photo that has
/// none. A date the file holds without a time of day (IPTC's alone) is written with one only once the
/// picker is touched.
///
/// **The place is one field**, which takes what the maps copy: decimal degrees, hemispheres, or degrees,
/// minutes and seconds (`PhotoLocation(coordinates:)`). An empty field takes the place away. A new place
/// has no altitude: the camera measured the old one at the old spot.
extension PhotoMetadataEditor {
    /// The date's box, picker and zone, the place's field, the place in words under it, and `maps`.
    func makeWhenRows(maps: NSButton) -> [NSView] {
        dateBox.target = self
        dateBox.action = #selector(dateBoxChanged(_:))
        dateBox.state = original.dateTaken == nil ? .off : .on
        dateBox.setAccessibilityLabel(PhotoDetailsText.takenLabel)

        datePicker.datePickerStyle = .textFieldAndStepper
        datePicker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        datePicker.target = self
        datePicker.action = #selector(dateChanged(_:))
        datePicker.setAccessibilityLabel(PhotoDetailsText.takenLabel)
        let shown = original.dateTaken ?? Self.wallClock(of: fallbackDate)
        fillZones(selecting: original.dateTaken?.utcOffset)
        zonePopup.target = self
        zonePopup.action = #selector(zoneChanged(_:))
        if let shown { show(shown) }
        datePicker.isEnabled = dateBox.state == .on
        zonePopup.isEnabled = dateBox.state == .on
        let date = NSStackView(views: [dateBox, datePicker, zonePopup])
        date.orientation = .horizontal
        date.alignment = .centerY
        date.spacing = 6

        placeField.stringValue = original.location?.coordinatesText ?? ""
        placeField.placeholderString = String(
            localized: "Latitude, longitude",
            comment: "Get Info's Image tab: placeholder of the place field, which takes \"48.8582, 2.2945\"."
        )
        placeField.delegate = self
        placeField.setAccessibilityLabel(PhotoDetailsText.placeLabel)
        placeNote.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        placeNote.lineBreakMode = .byTruncatingTail
        placeNote.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        showPlaceNote()
        maps.isEnabled = original.location != nil

        return [
            AttributeRow.make(label: PhotoDetailsText.takenLabel, control: date),
            AttributeRow.make(label: PhotoDetailsText.placeLabel, control: placeField),
            AttributeRow.make(label: "", control: placeNote),
            AttributeRow.make(label: "", control: maps)
        ]
    }

    // MARK: - The date

    /// The offsets the pop-up offers: every whole hour from −12 to +14 and the zones between them that
    /// keep a half or a quarter, with the file's own wherever it falls.
    static let zoneOffsets: [Int] = {
        let hours = (-12...14).map { $0 * 3600 }
        let between = [
            -34200,
            -12600,
            12600,
            16200,
            19800,
            20700,
            23400,
            31500,
            34200,
            37800,
            45900,
            49500
        ]
        return (hours + between).sorted()
    }()

    /// The pop-up's items: no zone, then each offset, named as the tab names a date's ("GMT+5:30").
    func fillZones(selecting offset: Int?) {
        zonePopup.removeAllItems()
        Self.addZones(to: zonePopup, including: offset)
        if let item = zonePopup.itemArray.first(where: { $0.representedObject as? Int == offset }) {
            zonePopup.select(item)
        } else {
            zonePopup.selectItem(at: 0)
        }
    }

    /// Adds no zone, then each offset with `offset` among them, to the end of `popup`. An offset item
    /// holds its seconds as its `representedObject`; the no-zone item holds none. The tab for several
    /// photos uses them too (``PhotoBatchEditor``).
    static func addZones(to popup: NSPopUpButton, including offset: Int?) {
        popup.addItem(withTitle: String(
            localized: "No time zone",
            comment: "Get Info's Image tab: the zone pop-up's item for a date taken that names no zone."
        ))
        popup.menu?.addItem(.separator())
        var offsets = zoneOffsets
        if let offset, !offsets.contains(offset) { offsets = (offsets + [offset]).sorted() }
        for seconds in offsets {
            guard let zone = TimeZone(secondsFromGMT: seconds) else { continue }
            let style = Date.FormatStyle(date: .omitted, time: .omitted, timeZone: zone)
                .timeZone(.localizedGMT(.short))
            let item = NSMenuItem(title: Date.now.formatted(style), action: nil, keyEquivalent: "")
            item.representedObject = seconds
            popup.menu?.addItem(item)
        }
    }

    /// The offset the pop-up names, `nil` for no zone.
    var selectedOffset: Int? {
        zonePopup.selectedItem?.representedObject as? Int
    }

    /// The date the picker and the pop-up name.
    func pickedDate() -> PhotoDate? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = datePicker.timeZone ?? .gmt
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: datePicker.dateValue
        )
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return PhotoDate(
            year: year, month: month, day: day,
            hour: parts.hour ?? 0, minute: parts.minute ?? 0, second: parts.second ?? 0,
            utcOffset: selectedOffset
        )
    }

    /// Puts `date` in the picker, its clock shown as written.
    private func show(_ date: PhotoDate) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = date.timeZone
        datePicker.calendar = calendar
        datePicker.timeZone = date.timeZone
        datePicker.dateValue = date.date
    }

    /// The clock `date` reads on this Mac, as a date in no zone.
    private static func wallClock(of date: Date) -> PhotoDate? {
        let parts = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        return PhotoDate(
            year: year, month: month, day: day,
            hour: parts.hour, minute: parts.minute, second: parts.second
        )
    }

    @objc func dateChanged(_: Any?) {
        dateTouched = true
        if dateBox.state == .on { working.dateTaken = pickedDate() }
        onChange?()
    }

    /// A new zone keeps the clock as written and moves the moment.
    @objc func zoneChanged(_: Any?) {
        guard let date = pickedDate() else { return }
        show(date)
        dateTouched = true
        if dateBox.state == .on { working.dateTaken = date }
        onChange?()
    }

    @objc func dateBoxChanged(_: Any?) {
        let on = dateBox.state == .on
        datePicker.isEnabled = on
        zonePopup.isEnabled = on
        working.dateTaken = on ? (dateTouched ? pickedDate() : original.dateTaken ?? pickedDate()) : nil
        onChange?()
    }

    // MARK: - The place

    /// Reads the place field: the place as read while its text is as it was, none when it is empty, and
    /// otherwise what it names, if it names a place.
    func placeChanged() {
        let text = placeField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = PhotoLocation(coordinates: text)
        placeIsValid = text.isEmpty || parsed != nil
        if text == original.location?.coordinatesText || !placeIsValid {
            working.location = original.location
        } else {
            working.location = parsed
        }
        showPlaceNote()
        onPlaceChange?(placeIsValid ? working.location : nil)
    }

    /// The place in degrees, minutes and seconds with its altitude, or what is wrong with the field.
    private func showPlaceNote() {
        guard placeIsValid else {
            placeNote.stringValue = String(
                localized: "Not a place, like “48.8582, 2.2945”",
                comment: "Get Info's Image tab: under a place field holding something that is not coordinates."
            )
            placeNote.textColor = .systemOrange
            return
        }
        placeNote.textColor = .secondaryLabelColor
        guard let location = working.location else {
            placeNote.stringValue = ""
            return
        }
        let place = PhotoDetailsText.place(location)
        placeNote.stringValue = location.altitude.map { "\(place) · \(PhotoDetailsText.altitude($0))" } ?? place
    }
}
