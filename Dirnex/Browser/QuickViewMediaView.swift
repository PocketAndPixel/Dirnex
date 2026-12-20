import AppKit
import AVKit
import DirnexCore

/// Quick View's player for a movie or a sound (PLAN.md §M42 ▸ Slice 1): AVKit's `AVPlayerView` and the
/// one `AVPlayer` it drives, for as long as the surface lives.
///
/// In-process, which is the reason it exists. Quick Look drew these files before, in another process,
/// where the surface has to swallow every click on its behalf (docs/NOTES.md ▸ AppKit), so its play
/// button could be seen and never pressed. This view's controls take the mouse, a click on the picture
/// plays and pauses (`QuickViewPictureClickView`), and the keys reach the player from the file table:
/// ⌘P plays and pauses too, and the ⇧-keys move along the timeline (`QuickViewScroll.timelineTarget`).
///
/// Nothing plays until it is asked to: by ⌘P or a click, or by the surface once a file is up when Settings says
/// movies and sounds play on their own (`play()`). `stop()` is what every way off the file calls, so
/// a sound never goes on after the cursor or the mode has left it.
///
/// A file AVFoundation will not play gets `card` in the player's place, naming what it is kept in
/// (PLAN.md §M42 ▸ Slice 2), unless it is a Matroska, WebM or AVI file the core can read and this Mac
/// can decode, which plays in `sampleBufferView` instead (Slices 4 and 5).
///
/// A file with several sounds opens on the first in the language last picked, else in the app's, and the
/// header's menu or ⌥⌘P plays another (▸ Sound tracks, `QuickViewMediaView+Sound`). A Matroska film's
/// subtitles, an MP4's and a MOV's show over the picture by the same rule, and the header's menu or ⌥⌘T
/// picks them (§M45 ▸ Slices 4, 7 and 9, `+Subtitles`).
@MainActor
final class QuickViewMediaView: NSView {
    let playerView = AVPlayerView()
    let player = AVPlayer()
    /// What a file nothing here can play shows instead of the player. Internal, for the tests.
    let card = QuickViewMediaCard()
    /// Where a file the core reads plays (Matroska, WebM, AVI), and the player playing it. Internal,
    /// for the tests.
    let sampleBufferView = QuickViewSampleBufferView()
    var sampleBufferPlayer: SampleBufferPlayer?

    /// What the file on screen holds, for the header, or `nil` before it has been read.
    private(set) var summary: MediaSummary?
    /// The file the player has up, or is opening after `prepareForNext(_:)`; `nil` once it is stopped,
    /// and with the card up.
    private(set) var url: URL?
    /// The alternative sounds of the file `player` has up, or `nil` for one with fewer than two.
    /// Internal, for `QuickViewMediaView+Sound`.
    var audibleOptions: QuickViewAudibleOptions?
    /// The subtitles of the file `player` has up, when the core reads any in it, and the view over the
    /// picture they are drawn in. Internal, for `QuickViewMediaView+Subtitles`.
    var mp4Subtitles: QuickViewMP4Subtitles?
    let mp4SubtitleView = QuickViewSubtitleView()
    /// Takes a click on AVKit's picture. Internal, for the tests.
    let pictureClickView = QuickViewPictureClickView()
    /// The language a file's sound and subtitles are picked in while nobody has picked another: the
    /// app's, which a test may set to another.
    var soundLanguage = Bundle.main.preferredLocalizations.first
    /// The sound and the subtitles last picked by hand, which a file opens on (§M45 ▸ Slice 9). Kept
    /// nowhere until the surface hands over its own.
    var trackPicks = QuickViewTrackPicksStore(defaults: nil)
    /// The sound made to play here, as the file opened or by a pick, against which a change made in
    /// AVKit's own menu shows. Internal, for `QuickViewMediaView+Sound`.
    var chosenSound: UInt64?
    /// Told whenever what the header says about the player may have moved: a second of playback, a
    /// start or a stop, a seek, a new file. Set by the surface, which redraws its caption.
    var onReadoutChange: (() -> Void)?
    /// What a click on the picture does, in either half of the player. Set by the surface, which plays or
    /// pauses and shows that it did.
    var onPictureClick: (() -> Void)?
    /// The player's periodic report, attached while a file is up and taken off by `stop()`, so a player
    /// with nothing in it reports nothing.
    private var timeObserver: Any?
    /// Tells the header of every change of rate, the stop at the end of the file among them, which the
    /// periodic report misses: its last call at the end comes while the rate is still 1, and the rate
    /// drops to 0 about 30 ms later with no call after it (probed 2026-11-21). AVKit's own play
    /// button changes the rate too.
    private var rateObservation: NSKeyValueObservation?
    /// Set between `prepareForNext(_:)` and the next file going up: the previous file stays on screen,
    /// paused, while the next one opens, but the header already names the next one and must not
    /// carry the previous one's place beside it.
    private var isAwaitingNext = false
    /// How often the readout is asked again while a file plays. It shows whole seconds, and four
    /// asks a second keep its tick within a quarter of one.
    private static let readoutInterval = CMTime(value: 1, timescale: 4)

    init() {
        super.init(frame: .zero)
        player.isMuted = AppSound.isMuted
        playerView.player = player
        playerView.controlsStyle = .inline
        playerView.videoGravity = .resizeAspect
        // Quick View has its own full screen (⌃⌥Q), and a second one from inside the preview would
        // leave the window's mode behind it. Picture in picture and sharing would float the file off
        // a surface that follows the cursor.
        playerView.showsFullScreenToggleButton = false
        playerView.allowsPictureInPicturePlayback = false
        playerView.showsSharingServiceButton = false
        player.actionAtItemEnd = .pause
        // Between the picture and AVKit's controls.
        if let overlay = playerView.contentOverlayView {
            for view in [pictureClickView, mp4SubtitleView] {
                view.frame = overlay.bounds
                view.autoresizingMask = [.width, .height]
                overlay.addSubview(view)
            }
        }
        for view in [pictureClickView, sampleBufferView.clickView] {
            view.onClick = { [weak self] in self?.onPictureClick?() }
        }
        // Laid out by frame in `layout()`, not pinned, so nothing inside them reaches the pane. AVKit's
        // inline control bar asks for 750 pt at priority 499, above the panes' 250, and a pinned player
        // pushed its pane out to 762 pt. Hidden, it went on holding the pane after Quick View closed,
        // and no divider move could narrow it (2026-11-20, docs/NOTES.md ▸ Views, layout and hit
        // testing). A frame-sized child is a fixed width to the engine, which the 499 cannot move.
        for view in [playerView, sampleBufferView, card] {
            view.translatesAutoresizingMaskIntoConstraints = true
            view.autoresizingMask = []
            addSubview(view)
        }
        sampleBufferView.isHidden = true
        card.isHidden = true
        sampleBufferView.onSeek = { [weak self] seconds in self?.sampleBufferPlayer?.seek(
            to: seconds
        ) }
        // On the main queue rather than in the handler: KVO calls it inside the change, and the
        // readout is read on the main actor.
        rateObservation = player.observe(\.rate) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.onReadoutChange?() }
            }
        }
    }

    override func layout() {
        super.layout()
        for view in [playerView, sampleBufferView, card] where view.frame != bounds {
            view.frame = bounds
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Whether a file is loaded, which is what the keys and ⌘P need to have anything to act on.
    var hasItem: Bool { player.currentItem != nil || sampleBufferPlayer != nil }

    var isPlaying: Bool { sampleBufferPlayer?.isPlaying ?? (player.rate != 0) }

    /// Pause the file on screen and leave it there while `next` opens, as a picture stays until the
    /// next has decoded. Only the sound has to stop at once, and the header's readout goes blank.
    func prepareForNext(_ next: URL) {
        player.pause()
        if sampleBufferPlayer?.isPlaying == true { sampleBufferPlayer?.togglePlayback() }
        url = next
        isAwaitingNext = true
        onReadoutChange?()
    }

    /// The file up in the player and done opening, or `nil`: what another Quick View size can take
    /// over as it is (`QuickViewPreviewView.handOffMedia`). A file still opening is not, since the read
    /// opening it would land on the surface it left.
    var settledURL: URL? { hasItem && !isAwaitingNext ? url : nil }

    /// Whether the card is up in the player's place.
    var showsCard: Bool { !card.isHidden }

    /// Put `item` up, paused at its start, with what it holds for the header, on the sound `sounds`
    /// prefers when it offers a choice and with the subtitles that go with it.
    func show(
        _ item: AVPlayerItem,
        summary: MediaSummary,
        sounds: QuickViewAudibleOptions? = nil,
        subtitles: QuickViewMP4Subtitles.Opened? = nil
    ) {
        stopSampleBufferPlayer()
        isAwaitingNext = false
        card.isHidden = true
        playerView.isHidden = false
        self.summary = summary
        audibleOptions = sounds
        applyPreferredSound(to: item)
        showSubtitles(subtitles, of: item)
        observeSelection(of: item)
        player.replaceCurrentItem(with: item)
        observeTime()
        onReadoutChange?()
    }

    /// Put `playing` up for a file the core reads, paused at its start, with what it holds for the
    /// header (PLAN.md §M42 ▸ Slices 4 and 5). `player`, AVPlayer, is let go of its item first.
    func show(sampleBuffer playing: SampleBufferPlayer, summary: MediaSummary, icon: NSImage?) {
        stopSampleBufferPlayer()
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        audibleOptions = nil
        showSubtitles(nil, of: nil)
        observeSelection(of: nil)
        isAwaitingNext = false
        card.isHidden = true
        playerView.isHidden = true
        self.summary = summary
        sampleBufferPlayer = playing
        playing.onChange = { [weak self, weak playing] in
            guard let self, let playing else { return }
            sampleBufferView.update(seconds: playing.currentSeconds, duration: playing.duration)
            onReadoutChange?()
        }
        playing.onSubtitles = { [weak self] cues in self?.sampleBufferView.subtitleView.show(cues) }
        sampleBufferView.show(playing, icon: icon)
        sampleBufferView.isHidden = false
        onReadoutChange?()
    }

    /// Let the core's player go, if one is up.
    private func stopSampleBufferPlayer() {
        sampleBufferPlayer?.stop()
        sampleBufferPlayer = nil
        sampleBufferView.clear()
        sampleBufferView.isHidden = true
    }

    /// Put the card up for a file nothing here plays, letting go of whatever the player held.
    func showCard(_ content: QuickViewMediaCard.Content, icon: NSImage?) {
        stop()
        playerView.isHidden = true
        card.show(content, icon: icon)
        card.isHidden = false
    }

    /// Pause and let the file go. Called when the cursor leaves it, when Quick View closes, and before
    /// the next file is opened, so no sound outlives the file it belongs to.
    func stop() {
        stopSampleBufferPlayer()
        isAwaitingNext = false
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        summary = nil
        url = nil
        audibleOptions = nil
        showSubtitles(nil, of: nil)
        observeSelection(of: nil)
        card.isHidden = true
        onReadoutChange?()
    }

    /// What the header says about the player: whether it plays, where it is in the file and how long
    /// the file is, and what the file holds. `nil` with no file up, which leaves the header as it is
    /// for every other file.
    var readout: QuickViewMediaReadout? {
        guard hasItem, !isAwaitingNext else { return nil }
        let time = sampleBufferPlayer.map {
            MediaTimecode.readout(at: $0.currentSeconds, of: $0.duration)
        } ?? MediaTimecode.readout(at: player.currentTime().seconds, of: summary?.duration)
        return withSubtitles(withSounds(QuickViewMediaReadout(
            isPlaying: isPlaying,
            time: time,
            facts: summary?.facts ?? ""
        )))
    }

    /// Ask for the readout again every `readoutInterval` of playback. AVFoundation also calls the block
    /// when the time jumps and when playback starts, so ⌘P and a seek reach the header at once rather
    /// than at the next tick. The stop at the end of the file is `rateObservation`'s: this block's
    /// last call there comes before the rate drops.
    private func observeTime() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: Self.readoutInterval,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.onReadoutChange?() }
        }
    }

    /// Play the file on screen unless it plays already, which is what the surface asks once a file is
    /// up when Settings ▸ Panels says movies and sounds play on their own. Nothing, with the card up.
    ///
    /// Asked before AVFoundation has the item ready, which `AVPlayer` waits out by itself, and before
    /// the core's feed has handed its renderers a packet, as a seek while playing already is.
    func play() {
        guard hasItem, !isPlaying else { return }
        togglePlayback()
    }

    /// ⌘P. At the end it plays again from the start, as QuickTime Player does, rather than doing
    /// nothing at all.
    ///
    /// The header is told at once as well as by the time observer, which hears of the start only once
    /// playback has begun, and under load that can be after the clip has ended.
    func togglePlayback() {
        if let sampleBufferPlayer {
            sampleBufferPlayer.togglePlayback()
            return
        }
        guard let item = player.currentItem else { return }
        defer { onReadoutChange?() }
        if isPlaying {
            player.pause()
            return
        }
        if item.duration.isNumeric, player.currentTime() >= item.duration {
            player.seek(to: .zero)
        }
        player.play()
    }

    /// One of the ⇧-keys, as a move along the timeline. Exact, so ⇧← lands on the first frame and
    /// two presses of ⇧↓ are twenty seconds rather than two nearby keyframes.
    func seek(_ move: QuickViewScroll) {
        if let sampleBufferPlayer {
            sampleBufferPlayer.seek(move)
            return
        }
        guard let item = player.currentItem else { return }
        let duration = item.duration.isNumeric ? item.duration.seconds : nil
        let target = move.timelineTarget(from: player.currentTime().seconds, duration: duration)
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: .zero,
            toleranceAfter: .zero
        )
    }
}
