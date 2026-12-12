import AVFoundation
import DirnexCore

/// The subtitles of an MP4 or a MOV, which AVFoundation plays and the core reads (PLAN.md §M45 ▸ Slice 7).
///
/// AVFoundation draws text tracks itself only when the file puts them in an alternate group, and the
/// four films with subtitles on Oleg's share put nothing in one: AVPlayer neither lists their tracks nor
/// draws them, whatever is enabled by hand (probed 2026-12-12). It also names no track, where those
/// films say "Forced", "full" and "SDH". So the core reads the tracks of every MP4 (`MP4File`), and
/// their lines are drawn as a Matroska film's are (`QuickViewSubtitleView`).
///
/// **In a grouped file AVFoundation keeps its selection and draws nothing.** AVKit's own bar lists the
/// group's tracks, so the track showing is selected there too, with its drawing suppressed, and a pick
/// made there is followed. The group also offers what is no track of the file, the machine translations
/// macOS 27 adds among them, and one of those is left to AVFoundation to draw.
@MainActor
final class QuickViewMP4Subtitles {
    /// What opening a file found: its subtitle tracks, and AVFoundation's own options for them.
    struct Opened {
        let file: MP4File
        let tracks: [MP4Track]
        /// The language the file's sound names, for a file with no choice of sounds, which then name one
        /// at most.
        let soundLanguage: String?
        /// AVFoundation's group of the file's text tracks, or `nil` for a file with none.
        let group: AVMediaSelectionGroup?
        /// The option in `group` that is each track whole, by the track's ID. A track may have none, left
        /// out of the group the others are in.
        let options: [UInt64: AVMediaSelectionOption]
    }

    /// The file's subtitle tracks, for the header's menu.
    let tracks: [QuickViewSubtitleTrack]
    /// The track showing, or `nil` for none.
    private(set) var showing: UInt64?
    /// Told the lines to draw when they change.
    var onCues: (([SubtitleCue]) -> Void)?

    private let opened: Opened
    private let item: AVPlayerItem
    private let feed: MP4SubtitleFeed
    private let output = AVPlayerItemLegibleOutput()
    private var shownCues: [SubtitleCue] = []
    private var timer: Timer?
    /// Until the item is ready, when the track showing is selected in it (`settle`).
    private var readiness: NSKeyValueObservation?

    /// The subtitles of `item`, which is not up yet, on the track that shows as it opens: `picked` is what
    /// was last picked, `sound` the language playing, and `language` the app's.
    init(
        _ opened: Opened,
        of item: AVPlayerItem,
        picked: SubtitlePick? = nil,
        sound: String?,
        language: String?
    ) {
        self.opened = opened
        self.item = item
        tracks = opened.tracks.map(QuickViewSubtitleTrack.init(mp4:))
        feed = MP4SubtitleFeed(file: opened.file, tracks: opened.tracks)
        showing = SubtitleChoice.atOpen(
            opened.tracks,
            picked: picked,
            sound: sound ?? opened.soundLanguage,
            language: language
        ).map { UInt64($0.id) }
        guard opened.group != nil else { return }
        output.suppressesPlayerRendering = true
        item.add(output)
        readiness = item.observe(\.status) { [weak self] _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.settle() }
            }
        }
    }

    /// Whether AVFoundation is done with choosing for itself. Internal, for the tests.
    var isSettled: Bool { readiness == nil }

    /// Select the track showing in AVFoundation's group as the item becomes ready, and follow picks from
    /// then on.
    ///
    /// Not before: AVFoundation puts its own choice, a track's forced lines, in place of a selection made
    /// in the first grouped file a process opens, while the file is getting ready (24 fresh processes of
    /// 24, probed 2026-12-12). One made here held 15 times of 15.
    private func settle() {
        guard !isSettled, item.status == .readyToPlay, let group = opened.group else { return }
        readiness = nil
        item.select(showingOption, in: group)
    }

    /// Show the track `id`, or none with `nil`. Nothing for one the file does not have.
    func select(_ id: UInt64?) {
        if let id, !tracks.contains(where: { $0.id == id }) { return }
        guard id != showing else { return }
        show(id)
        guard let group = opened.group else { return }
        output.suppressesPlayerRendering = true
        item.select(showingOption, in: group)
    }

    /// The next track, after the last none, then the first again.
    func selectNext() {
        select(SubtitleChoice.next(after: showing, in: tracks.map(\.id)))
    }

    /// Show the track picked in AVKit's own menu, when the selection is no longer the one made here. Not
    /// before the item has settled, when a change is AVFoundation's own. Returns whether a track of the
    /// file's or Off was picked, rather than one left to AVFoundation.
    @discardableResult
    func followSelection() -> Bool {
        guard let group = opened.group, isSettled else { return false }
        let option = item.currentMediaSelection.selectedMediaOption(in: group)
        guard option != showingOption else { return false }
        let picked = opened.options.first { $0.value == option }?.key
        let isOurs = option == nil || picked != nil
        output.suppressesPlayerRendering = isOurs
        show(picked)
        return isOurs
    }

    /// Stop checking, for good.
    func stop() {
        timer?.invalidate()
        timer = nil
        readiness = nil
        onCues = nil
        feed.stop()
    }

    private var showingOption: AVMediaSelectionOption? {
        showing.flatMap { opened.options[$0] }
    }

    private func show(_ id: UInt64?) {
        showing = id
        watch()
    }

    /// Check which lines show, at once and then twenty times a second while a track does, as the core's
    /// player does for a Matroska film's (`SampleBufferPlayer.watchSubtitles`) and for the same reason:
    /// a seek made while paused has to be followed too.
    func watch() {
        if showing == nil {
            timer?.invalidate()
            timer = nil
        } else if timer == nil {
            let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
                // The run loop keeps the timer, so one whose owner was let go without `stop` ends here.
                if self == nil { timer.invalidate() }
                MainActor.assumeIsolated { self?.refresh() }
            }
            // `.common`, so the lines go on changing while a menu is open or the timeline is dragged.
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
        refresh()
    }

    private func refresh() {
        let seconds = item.currentTime().seconds
        var cues: [SubtitleCue] = []
        if let showing, seconds.isFinite {
            cues = feed.showing(track: showing, at: Int64((seconds * 1_000_000_000).rounded()))
        }
        guard cues != shownCues else { return }
        shownCues = cues
        onCues?(cues)
    }
}

extension QuickViewMP4Subtitles.Opened {
    /// `asset`'s subtitles, or `nil` for a file with none the core reads, whose text AVFoundation is left
    /// to draw as it does.
    @MainActor
    static func load(_ asset: AVURLAsset, file: MP4File?) async -> Self? {
        guard let file, !file.subtitles.isEmpty else { return nil }
        var tracks = file.subtitles
        for index in tracks.indices where tracks[index].language == nil {
            // A Macintosh language number, which AVFoundation has the names of.
            let track = try? await asset.loadTrack(
                withTrackID: CMPersistentTrackID(tracks[index].id)
            )
            tracks[index].language = await track?.languageName
        }
        var soundLanguage: String?
        for sound in (try? await asset.loadTracks(withMediaType: .audio)) ?? []
            where MediaLanguage.primary(soundLanguage) == nil {
            soundLanguage = await sound.languageName
        }
        let group = try? await asset.loadMediaSelectionGroup(for: .legible)
        var options: [UInt64: AVMediaSelectionOption] = [:]
        for option in group?.options ?? [] {
            // Each track is listed twice, whole and by its forced lines alone, and a translation is no
            // track of the file's, its ID 100 above one's.
            guard let id = option.trackID.map(UInt64.init),
                  tracks.contains(where: { UInt64($0.id) == id }),
                  !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles)
            else { continue }
            options[id] = option
        }
        return Self(
            file: file,
            tracks: tracks,
            soundLanguage: soundLanguage,
            group: group,
            options: options
        )
    }
}

/// Reads a subtitle track's lines ahead of the clock on a queue of its own, for the main actor to ask
/// which of them show: a line is a read of its own, about 10 ms over a share.
///
/// `@unchecked Sendable` for what `lock` guards; `readers` are touched on `queue` alone.
final class MP4SubtitleFeed: @unchecked Sendable {
    private struct Stretch {
        let track: UInt64
        let range: Range<Int64>
    }

    private let queue = DispatchQueue(
        label: "app.dirnex.quickview.mp4subtitles",
        qos: .userInitiated
    )
    private var readers: [UInt64: MP4SubtitleReader]
    private let lock = NSLock()
    private var lists: [UInt64: SubtitleCueList] = [:]
    /// The stretch last asked for, and whether the queue has yet to take it up.
    private var asked: Stretch?
    private var isWaiting = false
    private var isStopped = false

    /// How far ahead of the clock lines are read, in nanoseconds.
    private let lead: Int64
    /// How much is read at a time: a stretch asked for while one is being read, as a drag along the
    /// timeline asks for many, waits for a part at most.
    private static let part: Int64 = 5_000_000_000

    init(file: MP4File, tracks: [MP4Track], lead: Int64 = 30_000_000_000) {
        self.lead = lead
        readers = Dictionary(uniqueKeysWithValues: tracks.map {
            (UInt64($0.id), MP4SubtitleReader(file: file, track: $0))
        })
    }

    /// The lines of `track` showing at `time`, in nanoseconds, of those read so far. Asks for the ones
    /// after it when fewer than half of `lead` has been asked for.
    func showing(track: UInt64, at time: Int64) -> [SubtitleCue] {
        lock.withLock {
            let isCovered = asked.map {
                $0.track == track && $0.range.contains(time)
                    && $0.range.upperBound - time > lead / 2
            }
            if isCovered != true {
                asked = Stretch(track: track, range: time..<time + lead)
                if !isWaiting {
                    isWaiting = true
                    queue.async { [self] in read() }
                }
            }
            return lists[track]?.showing(at: time) ?? []
        }
    }

    /// How many lines of `track` have been read. For the tests.
    func count(track: UInt64) -> Int {
        lock.withLock { lists[track]?.cues.count ?? 0 }
    }

    func stop() {
        lock.withLock { isStopped = true }
    }

    /// Read the stretch asked for, part by part, until it is read, another is asked for, or the player
    /// has gone. On `queue`.
    private func read() {
        guard let stretch = lock.withLock({ () -> Stretch? in
            isWaiting = false
            return isStopped ? nil : asked
        }) else { return }
        var start = stretch.range.lowerBound
        while start < stretch.range.upperBound {
            let end = min(start + Self.part, stretch.range.upperBound)
            let cues = readers[stretch.track]?.cues(from: start, to: end) ?? []
            let goesOn = lock.withLock {
                for cue in cues {
                    lists[stretch.track, default: SubtitleCueList()].insert(cue)
                }
                return !isWaiting && !isStopped
            }
            guard goesOn else { return }
            start = end
        }
    }
}
