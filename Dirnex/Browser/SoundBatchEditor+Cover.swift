import AppKit
import DirnexCore

/// The cover row of the Audio tab for several songs (PLAN.md §M46 ▸ Slice 10): one picture set on every
/// song, or every song's cover removed.
///
/// **The box follows the edit.** A picture taken or Remove Cover ticks it; unticked, the songs keep their
/// own covers and the square says so. The songs' covers are not read, since telling whether they are one
/// picture means reading every song's, so the square starts empty. Ticking the box with no picture taken
/// asks for one, as Choose Picture… does.
extension SoundBatchEditor {
    func setUpCover() {
        coverBox.target = self
        coverBox.action = #selector(coverBoxChanged(_:))
        coverBox.setAccessibilityLabel(SoundCoverText.label)
        cover.onChange = { [weak self] in self?.coverChanged() }
    }

    func makeCoverRow() -> NSView {
        let width = AttributesControllerLayout.noteWidth - AttributeRow.labelWidth - 80 - 60
        let line = NSStackView(views: [coverBox, cover.makeView(noteWidth: width)])
        line.orientation = .horizontal
        line.alignment = .top
        line.spacing = 6
        return AttributeRow.make(
            label: String(
                localized: "Cover:",
                comment: "Get Info's Audio tab: the picture the file carries, its album's cover."
            ),
            view: line
        )
    }

    private func coverChanged() {
        coverBox.state = cover.edit == nil ? .off : .on
        onChange?()
    }

    /// Unticked, the songs keep their covers; ticked with nothing taken, it asks for a picture and goes
    /// back off if none is chosen.
    @objc func coverBoxChanged(_ sender: NSButton) {
        if sender.state == .off {
            cover.reset()
        } else if cover.edit == nil {
            sender.state = .off
            cover.choose(sender)
        }
        onChange?()
    }
}
