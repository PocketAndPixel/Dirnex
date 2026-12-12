import AVFoundation
import DirnexCore

/// The subtitles of a file the core's player plays (PLAN.md §M45 ▸ Slice 4): which track shows, and the
/// cues of it to draw as the clock moves.
///
/// The file opens on the track `SubtitleChoice.atOpen` picked, or on none, and the header's menu or
/// ⌥⌘T shows another, which `QuickViewMediaView` keeps for the next file, as it does a sound.
///
/// Which cues show is asked twenty times a second while a track is picked, on a timer rather than the
/// synchronizer's periodic report: that report stops while the clock does, and a seek made while paused
/// lands before the feed has read the cues at its target, so the check has to go on after it. Until then
/// a PGS track leaves what is on screen there, as the picture is, rather than blink (§M45 ▸ Slice 8).
extension SampleBufferPlayer {
    /// The file's subtitle tracks, for the header's menu.
    var subtitles: [QuickViewSubtitleTrack] { preparation.subtitles }

    /// Whether the file has a subtitle track that can show, which the menu and ⌥⌘T need.
    var canShowSubtitles: Bool { !preparation.subtitleFormats.isEmpty }

    /// The picture's size as it is shown, its pixels' aspect applied, which places the subtitles on it;
    /// `nil` for a sound alone.
    var pictureSize: CGSize? {
        guard let description = preparation.video?.description else { return nil }
        let size = CMVideoFormatDescriptionGetPresentationDimensions(
            description,
            usePixelAspectRatio: true,
            useCleanAperture: false
        )
        return size.width > 0 && size.height > 0 ? size : nil
    }

    /// Show the subtitle track `id`, or none with `nil`. Nothing for a track that cannot show.
    func selectSubtitle(_ id: UInt64?) {
        if let id, preparation.subtitleFormats[id] == nil { return }
        guard id != showingSubtitle else { return }
        showingSubtitle = id
        showPictureSubtitle(id)
        watchSubtitles()
        onChange?()
    }

    /// ⌥⌘T: the next track that shows, after the last none, then the first again.
    func selectNextSubtitle() {
        guard canShowSubtitles else { return }
        let ids = subtitles.filter(\.canShow).map(\.id)
        selectSubtitle(SubtitleChoice.next(after: showingSubtitle, in: ids))
    }

    /// Start or stop the check of which cues show, as a track is picked or none is, and check at once.
    func watchSubtitles() {
        if showingSubtitle == nil {
            subtitleTimer?.invalidate()
            subtitleTimer = nil
        } else if subtitleTimer == nil {
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSubtitles() }
            }
            // `.common`, so the cues go on changing while a menu is open or the timeline is dragged.
            RunLoop.main.add(timer, forMode: .common)
            subtitleTimer = timer
        }
        refreshSubtitles()
    }

    /// Tell `onSubtitles` the cues showing now, when they differ from the last told.
    func refreshSubtitles() {
        // What has been read is from before a seek until the feed has made it.
        if isSeeking, showingSubtitle.map({ preparation.subtitleFormats[$0] }) == .pgs { return }
        let cues = showingSubtitle.map { subtitleCues.showing(track: $0, at: currentSeconds) } ?? []
        guard let cues, cues != shownCues else { return }
        shownCues = cues
        onSubtitles?(cues)
    }
}
