import AppKit
import AVFoundation
import DirnexCore

/// The subtitles of the movie on screen (PLAN.md §M45 ▸ Slice 4): which track shows, the header's menu
/// of them, and ⌥⌘T stepping to the next, with none after the last.
///
/// A Matroska file's SubRip, ASS and PGS tracks, which the core's player reads with the rest of the film, and
/// the text tracks of an MP4 or a MOV, which AVPlayer plays and the core reads beside it
/// (`QuickViewMP4Subtitles`, §M45 ▸ Slice 7). Both are drawn over the picture the same way
/// (`QuickViewSubtitleView`). A file opens on its full subtitles in the app's language, or on what was
/// last picked, Off among it (`SubtitleChoice.atOpen`): a pick is kept for the files opened after it
/// (`QuickViewTrackPicksStore`, §M45 ▸ Slice 9).
extension QuickViewMediaView {
    /// The file's subtitle tracks, for the header's menu; empty for a file with none the core reads.
    var subtitles: [QuickViewSubtitleTrack] {
        sampleBufferPlayer?.subtitles ?? mp4Subtitles?.tracks ?? []
    }

    /// The `id` of the subtitle track showing, or `nil` with none.
    var showingSubtitle: UInt64? {
        if let sampleBufferPlayer { return sampleBufferPlayer.showingSubtitle }
        return mp4Subtitles?.showing
    }

    /// Whether a subtitle track can show, which the header's menu and ⌥⌘T need.
    var canShowSubtitles: Bool { sampleBufferPlayer?.canShowSubtitles ?? (mp4Subtitles != nil) }

    /// Show the subtitle track `id`, or none with `nil`, and keep the choice for the next file.
    func selectSubtitle(_ id: UInt64?) {
        if let sampleBufferPlayer {
            sampleBufferPlayer.selectSubtitle(id)
        } else {
            mp4Subtitles?.select(id)
            onReadoutChange?()
        }
        if showingSubtitle == id { rememberSubtitle() }
    }

    /// ⌥⌘T. Every step is a pick, so what is kept is where the stepping stops.
    func selectNextSubtitle() {
        if let sampleBufferPlayer {
            sampleBufferPlayer.selectNextSubtitle()
        } else {
            mp4Subtitles?.selectNext()
            onReadoutChange?()
        }
        rememberSubtitle()
    }

    /// Keep the track showing, just picked, by its language, kind, name and form, or Off with none showing.
    /// Nothing for a file with no subtitles to pick among.
    func rememberSubtitle() {
        guard canShowSubtitles else { return }
        guard let showingSubtitle else {
            trackPicks.picks.subtitle = .off
            return
        }
        guard let track = subtitles.first(where: { $0.id == showingSubtitle }) else { return }
        trackPicks.picks.subtitle = .track(
            language: MediaLanguage.primary(track.language),
            kind: track.kind,
            name: track.name,
            isPicture: track.isPicture
        )
    }

    /// Show the subtitles of `item`, an MP4's or a MOV's, before it goes up, or stand the last file's
    /// down with `nil`. After its sound is picked, whose language decides which track it opens on.
    ///
    /// AVFoundation stops choosing for itself while these show: an `AVPlayerView` over a player that
    /// does puts its own choice, a track's forced lines, in place of the selection once the item is
    /// ready (18 of 18, probed 2026-12-12). For a file the core reads no subtitles of, its choice is
    /// the one there was.
    func showSubtitles(_ opened: QuickViewMP4Subtitles.Opened?, of item: AVPlayerItem?) {
        mp4Subtitles?.stop()
        mp4Subtitles = nil
        mp4SubtitleView.show([])
        player.appliesMediaSelectionCriteriaAutomatically = opened?.group == nil
        guard let opened, let item else { return }
        let sound = audibleOptions.flatMap { options in
            let playing = options.playing(in: item)
            return options.sounds.first { $0.id == playing }?.language
        }
        let subtitles = QuickViewMP4Subtitles(
            opened,
            of: item,
            picked: trackPicks.picks.subtitle,
            sound: sound,
            language: soundLanguage
        )
        mp4Subtitles = subtitles
        mp4SubtitleView.pictureSize = summary?.pictureSize.map {
            CGSize(width: $0.width, height: $0.height)
        }
        subtitles.onCues = { [weak self] cues in self?.mp4SubtitleView.show(cues) }
        subtitles.watch()
    }

    /// `readout` with the file's subtitle tracks and the one showing, for the header's menu.
    func withSubtitles(_ readout: QuickViewMediaReadout) -> QuickViewMediaReadout {
        guard canShowSubtitles else { return readout }
        var readout = readout
        readout.subtitles = subtitles
        readout.showingSubtitle = showingSubtitle
        return readout
    }
}
