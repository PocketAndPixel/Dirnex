import AppKit

/// The subtitle tracks in a movie's readout (PLAN.md §M45 ▸ Slice 4): a button after the sound naming
/// the track showing, or Off, whose menu lists Off and every track, those that cannot show named so and
/// greyed, as the sound's menu greys a sound that cannot play.
extension QuickViewHeaderView {
    /// Styled as the sound's button is, with a speech bubble for a symbol.
    func buildSubtitleButton() {
        subtitleButton.isBordered = false
        subtitleButton.imagePosition = .imageLeading
        subtitleButton.imageHugsTitle = true
        subtitleButton.contentTintColor = .secondaryLabelColor
        subtitleButton.image = NSImage(
            systemSymbolName: "captions.bubble.fill",
            accessibilityDescription: nil
        )?.withSymbolConfiguration(.init(pointSize: 9, weight: .regular))
        subtitleButton.setAccessibilityLabel(String(
            localized: "Subtitles",
            comment: "Accessibility label of the Quick View header button that lists a movie's subtitle tracks."
        ))
        // As the sound's: a click must not take focus from the file list under the preview.
        subtitleButton.refusesFirstResponder = true
        subtitleButton.target = self
        subtitleButton.action = #selector(subtitleClicked(_:))
        subtitleButton.lineBreakMode = .byTruncatingTail
        subtitleButton.setContentCompressionResistancePriority(
            QuickViewHeaderPriority.subtitle,
            for: .horizontal
        )
        subtitleButton.isHidden = true
        subtitleMenu.autoenablesItems = false
    }

    /// "Off", for the menu's first item and the button while no track shows.
    static var subtitlesOff: String {
        String(
            localized: "Off",
            comment: "Quick View subtitle menu and button: no subtitles show."
        )
    }

    /// Show the button for `media`'s subtitles when it has a track to show, after the sound's button or,
    /// with none, after the readout; and build its menu when the tracks or the one showing have changed.
    func showSubtitles(of media: QuickViewMediaReadout?) {
        let tracks = media?.subtitles ?? []
        let afterSound = !soundButton.isHidden
        subtitleButton.isHidden = tracks.isEmpty
        mediaConstraints.subtitleAfterSound?.isActive = !tracks.isEmpty && afterSound
        mediaConstraints.subtitleAfterPlayback?.isActive = !tracks.isEmpty && !afterSound
        mediaConstraints.nameClearsSubtitle?.isActive = !tracks.isEmpty
        let showing = media?.showingSubtitle
        guard tracks != shownSubtitles.tracks || showing != shownSubtitles.showing else { return }
        shownSubtitles = (tracks, showing)
        subtitleMenu.removeAllItems()
        let off = NSMenuItem(
            title: Self.subtitlesOff,
            action: #selector(subtitlePicked(_:)),
            keyEquivalent: ""
        )
        off.target = self
        off.tag = -1
        off.state = showing == nil ? .on : .off
        subtitleMenu.addItem(off)
        subtitleMenu.addItem(.separator())
        for track in tracks {
            let item = NSMenuItem(
                title: track.menuTitle,
                action: #selector(subtitlePicked(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.tag = Int(clamping: track.id)
            item.isEnabled = track.canShow
            item.state = track.id == showing ? .on : .off
            subtitleMenu.addItem(item)
        }
        let current = tracks.first { $0.id == showing }
        subtitleButton.attributedTitle = Self.chevronTitle(current?.title ?? Self.subtitlesOff)
        subtitleButton.toolTip = current?.line
    }

    @objc private func subtitleClicked(_ sender: NSButton) {
        subtitleMenu.popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.maxY + 4 : -4),
            in: sender
        )
    }

    @objc private func subtitlePicked(_ sender: NSMenuItem) {
        onPickSubtitle?(sender.tag < 0 ? nil : UInt64(sender.tag))
    }
}
