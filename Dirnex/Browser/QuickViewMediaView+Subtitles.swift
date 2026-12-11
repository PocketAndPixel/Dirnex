import AppKit
import DirnexCore

/// The subtitles of the movie on screen (PLAN.md §M45 ▸ Slice 4): which track shows, the header's menu
/// of them, and ⌥⌘T stepping to the next, with none after the last.
///
/// The core's player alone so far: a Matroska file's SubRip and ASS tracks, drawn over its picture
/// (`QuickViewSubtitleView`). An MP4's or MOV's text tracks are AVFoundation's, and Slice 6's. A file
/// opens on its forced track, or, with the sound in another language than the app's, on the app's
/// language's subtitles (`SubtitleChoice.atOpen`), and a pick holds for the file on screen only.
extension QuickViewMediaView {
    /// The file's subtitle tracks, for the header's menu; empty for a file the core does not play.
    var subtitles: [QuickViewSubtitleTrack] { sampleBufferPlayer?.subtitles ?? [] }

    /// The `id` of the subtitle track showing, or `nil` with none.
    var showingSubtitle: UInt64? { sampleBufferPlayer?.showingSubtitle }

    /// Whether a subtitle track can show, which the header's menu and ⌥⌘T need.
    var canShowSubtitles: Bool { sampleBufferPlayer?.canShowSubtitles ?? false }

    /// Show the subtitle track `id`, or none with `nil`.
    func selectSubtitle(_ id: UInt64?) {
        sampleBufferPlayer?.selectSubtitle(id)
    }

    /// ⌥⌘T.
    func selectNextSubtitle() {
        sampleBufferPlayer?.selectNextSubtitle()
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
