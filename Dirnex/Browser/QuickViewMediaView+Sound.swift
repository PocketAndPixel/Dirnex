import AppKit
import AVFoundation
import DirnexCore

/// The sound tracks of the movie on screen (PLAN.md §M42 ▸ Sound tracks): which one plays, the header's
/// menu of them, and ⌥⌘P stepping to the next.
///
/// A film carries several sounds where most MP4s carry one, and it opens on the first in the language
/// last picked, else in the app's (`MediaSoundChoice`), else on the file's own default. The core's player
/// picks it as it prepares a Matroska or AVI file; for AVFoundation's this picks among the file's
/// alternatives (`QuickViewAudibleOptions`). A pick's language and name are kept for the files opened
/// after it (`QuickViewTrackPicksStore`, Oleg, 2026-12-12), where it held for the file on screen alone
/// before.
extension QuickViewMediaView {
    /// The file's sounds, for the header's menu and the facts' tooltip; empty for one with a single
    /// sound AVFoundation plays, or with sounds it plays together.
    var sounds: [QuickViewSoundTrack] {
        sampleBufferPlayer?.sounds ?? audibleOptions?.sounds ?? []
    }

    /// The `id` of the sound playing, or `nil` with no choice of sound.
    var playingSound: UInt64? {
        if let sampleBufferPlayer { return sampleBufferPlayer.playingSound }
        guard let audibleOptions, let item = player.currentItem else { return nil }
        return audibleOptions.playing(in: item)
    }

    /// Whether another sound can be played in place of this one, which is what the header's menu and
    /// ⌥⌘P need: more than one sound decodes.
    var canSwitchSound: Bool {
        if let sampleBufferPlayer { return sampleBufferPlayer.canSwitchSound }
        return (audibleOptions?.sounds.count { $0.isDecodable } ?? 0) > 1
    }

    /// Play the sound `id` from where the player is, playing on or paused as it was, and keep it for the
    /// next file. Nothing for one this Mac cannot decode.
    func selectSound(_ id: UInt64) {
        if let sampleBufferPlayer {
            sampleBufferPlayer.selectSound(id)
        } else {
            guard let audibleOptions, let item = player.currentItem,
                  audibleOptions.sounds.contains(where: { $0.id == id && $0.isDecodable })
            else { return }
            audibleOptions.play(id, in: item)
            onReadoutChange?()
        }
        guard playingSound == id else { return }
        chosenSound = id
        rememberSound()
    }

    /// Keep the language of the sound playing, just picked, and its name. Not a commentary's, which is
    /// picked for what it says rather than its language, nor one whose language the file does not name.
    private func rememberSound() {
        guard let sound = sounds.first(where: { $0.id == playingSound }), !sound.isSecondarySound,
              let language = MediaLanguage.primary(sound.language)
        else { return }
        trackPicks.picks.sound = SoundPick(language: language, name: sound.name)
    }

    /// Keep the sound picked in AVKit's own menu, which is the one playing once it is no longer the one
    /// made to play here. AVFoundation tells of changes while a file opens too, and the sound playing has
    /// been the one made to play in each (logged 2026-12-12, over three files in fresh processes).
    private func followSound() {
        guard let playing = playingSound, playing != chosenSound else { return }
        chosenSound = playing
        rememberSound()
    }

    /// ⌥⌘P: the next sound that decodes, after the last the first again.
    func selectNextSound() {
        let playable = sounds.filter(\.isDecodable)
        guard canSwitchSound, !playable.isEmpty else { return }
        let next = playable.firstIndex { $0.id == playingSound }.map { playable[
            ($0 + 1) % playable.count
        ] }
        selectSound((next ?? playable[0]).id)
    }

    /// Select on `item` the sound last picked or the app's language prefers among `audibleOptions`,
    /// before it is put up.
    ///
    /// Left alone, AVPlayer picks among a group's by the system's languages rather than the app's:
    /// probed 2026-11-21, a file whose default was Russian played English, the first of this Mac's
    /// languages. Sounds in no group it plays all at once. A selection made here holds over that pick (`alternatives` in `QuickViewSoundTrackTests` passes for Russian
    /// with `appliesMediaSelectionCriteriaAutomatically` on, on that same Mac).
    func applyPreferredSound(to item: AVPlayerItem) {
        chosenSound = nil
        guard let audibleOptions,
              let choice = MediaSoundChoice.preferred(
                  audibleOptions.sounds.filter(\.isDecodable),
                  picked: trackPicks.picks.sound,
                  language: soundLanguage
              )
        else { return }
        audibleOptions.play(choice.id, in: item)
        chosenSound = choice.id
    }

    /// Tell the header when `item`'s sound or subtitles change by any hand, or stop telling it with
    /// `nil`. AVKit draws its own menus of both for a file of alternatives, and a pick there while paused
    /// would leave the header naming the old one until playback next moved. A pick there is kept for the
    /// next file as one made here is.
    ///
    /// Selector-based and scoped to the one item, as every observer in the app is: the system drops a
    /// selector observer with its object, where a block's token would need a `deinit` that cannot
    /// touch it, and `object: nil` would wake every surface's player for any item's change.
    func observeSelection(of item: AVPlayerItem?) {
        let center = NotificationCenter.default
        center.removeObserver(
            self,
            name: AVPlayerItem.mediaSelectionDidChangeNotification,
            object: nil
        )
        guard let item else { return }
        center.addObserver(
            self,
            selector: #selector(selectionDidChange(_:)),
            name: AVPlayerItem.mediaSelectionDidChangeNotification,
            object: item
        )
    }

    /// On whatever thread AVFoundation posts from, so the header is told on the main one.
    @objc nonisolated private func selectionDidChange(_: Notification) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.followSelection() }
        }
    }

    /// Take up what changed, a pick in AVKit's own menus among it, and tell the header.
    private func followSelection() {
        if mp4Subtitles?.followSelection() == true { rememberSubtitle() }
        followSound()
        onReadoutChange?()
    }

    /// `readout` with the file's sounds: the menu's list and the one playing, and the facts' tooltip
    /// naming every one, which one plays and which this Mac cannot decode. The film on this Mac has four
    /// DTS tracks among nine, so a silent track left unnamed would read as a broken player.
    func withSounds(_ readout: QuickViewMediaReadout) -> QuickViewMediaReadout {
        var readout = readout
        let sounds = sounds
        let playing = playingSound
        let lines = QuickViewSoundTrack.tooltipLines(sounds, playing: playing)
        if !lines.isEmpty {
            readout.detail = ([readout.facts] + lines).filter { !$0.isEmpty }.joined(separator: "\n")
        }
        if canSwitchSound {
            readout.sounds = sounds
            readout.playingSound = playing
        }
        return readout
    }
}
