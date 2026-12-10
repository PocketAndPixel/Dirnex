import AppKit
import AVFoundation
import DirnexCore
import Testing

@testable import Dirnex

/// ASF in Quick View (PLAN.md §M44 ▸ Slices 1 and 2): AVFoundation refuses the container, the core reads
/// it, and a file holding codecs this Mac or the core decodes plays in the player Matroska and AVI play
/// through, while Windows Media Video other than WMV3 (``QuickViewWMV3Tests``) and WMA Pro get the card
/// naming them. The files are the core's ASF fixtures (`scripts/generate_asf_fixtures.py`).
@Suite("Quick View ASF")
@MainActor
struct QuickViewASFTests {
    nonisolated private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures/ASF")

    private static let budget = Duration.seconds(60)

    /// The fixture `name` copied into `tree` as `saved`.
    private func fixture(_ name: String, as saved: String, in tree: TempDirectory) throws -> URL {
        let url = tree.root.appendingPathComponent(saved)
        try FileManager.default.copyItem(at: Self.fixtures.appending(path: name), to: url)
        return url
    }

    private func surface() -> QuickViewPreviewView {
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        return view
    }

    private func show(_ url: URL, on view: QuickViewPreviewView) async throws {
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 3))
        try await settleUntil(within: Self.budget) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
    }

    @Test(
        "an ASF of MPEG-4 and MP3 plays in the core's player, paused, its facts from its own headers"
    )
    func opensInThePlayer() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try fixture("lavf-mpeg4-mp3.asf", as: "clip.asf", in: tree)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        let player = try #require(media.sampleBufferPlayer, "the core's player, not the card")
        #expect(!media.showsCard && !media.sampleBufferView.isHidden)
        #expect(media.hasItem && !media.isPlaying, "nothing plays until it is asked to")
        #expect(player.displayLayer != nil)
        let readout = try #require(view.headerView?.caption?.media)
        #expect(readout.facts == "64×48 · MPEG-4 · MP3")
        #expect(readout.time == "0:00 / 0:02")
    }

    @Test("⌘P plays it, every picture decoding and the MP3 taken, and pauses it")
    func playAndPause() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try fixture("lavf-mpeg4-mp3.asf", as: "clip.wmv", in: tree)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        let player = try #require(media.sampleBufferPlayer)
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { player.currentSeconds > 0.3 }
        // The clip is two seconds. In a full run (2026-12-09) it had played to its end and paused
        // itself before this ⌘P, which then started it again.
        if player.currentSeconds < 1.8 {
            media.togglePlayback()
            #expect(!media.isPlaying)
        }
        if #available(macOS 14.4, *) {
            let metrics = try #require(
                await player.displayLayer?.sampleBufferRenderer.videoPerformanceMetrics
            )
            #expect(metrics.totalNumberOfFrames > 0)
            #expect(metrics.numberOfCorruptedFrames == 0, "every picture decoded")
        }
        #expect(player.audioError == nil, "the MP3 was taken")
    }

    @Test("a .wma of MP3 packed three frames to an object plays, its frames cut apart")
    func packedSound() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try fixture("minted-mp3-packed.asf", as: "tone.wma", in: tree)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        let player = try #require(media.sampleBufferPlayer, "the core's player, not the card")
        #expect(view.headerView?.caption?.media?.facts == "MP3")
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { player.currentSeconds > 0.5 }
        media.togglePlayback()
        #expect(player.audioError == nil)
    }

    /// AudioToolbox decodes every frame of a packet it is told holds one, so what the renderer gets
    /// wrong for an object fed whole is time: each packet says it lasts one frame (26 ms) and plays three.
    /// Measured 2026-12-09 with the split turned off: 14 packets stating 366 ms that decode to 1 045.
    @Test("the packed MP3's packets last, by their own times, as long as the sound they decode to")
    func packedSoundTimes() throws {
        let file = try ASFFile(
            source: FileByteSource(url: Self.fixtures.appending(path: "minted-mp3-packed.asf"))
        )
        let prepared = try #require(SampleBufferPreparation.prepare(file, language: nil))
        let sound = try #require(prepared.audio)
        var demuxer = prepared.demuxer
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: sound.number) {
            packets.append(packet)
        }
        #expect(packets.count == 40)
        let stated = Double(packets.compactMap(\.duration).reduce(0, +)) / 1e9
        let decoded = try Double(decodedFrames(sound.description, packets.map(\.data))) / 44100
        #expect(abs(stated - decoded) < 0.03, "\(stated) s stated, \(decoded) s decoded")
    }

    /// How many frames AudioToolbox decodes `packets` to, each given as one packet of `description`.
    private func decodedFrames(_ description: CMFormatDescription, _ packets: [Data]) throws -> Int {
        let input = AVAudioFormat(cmAudioFormatDescription: description)
        let output = try #require(
            AVAudioFormat(standardFormatWithSampleRate: input.sampleRate, channels: 1)
        )
        let converter = try #require(AVAudioConverter(from: input, to: output))
        var next = 0
        var total = 0
        while true {
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 8192))
            var error: NSError?
            let status = converter.convert(to: buffer, error: &error) { _, state in
                guard next < packets.count else {
                    state.pointee = .endOfStream
                    return nil
                }
                let packet = packets[next]
                next += 1
                let compressed = AVAudioCompressedBuffer(
                    format: input,
                    packetCapacity: 1,
                    maximumPacketSize: packet.count
                )
                packet.copyBytes(
                    to: compressed.data.assumingMemoryBound(to: UInt8.self),
                    count: packet.count
                )
                compressed.byteLength = UInt32(packet.count)
                compressed.packetCount = 1
                compressed.packetDescriptions?[0] = AudioStreamPacketDescription(
                    mStartOffset: 0,
                    mVariableFramesInPacket: 0,
                    mDataByteSize: UInt32(packet.count)
                )
                state.pointee = .haveData
                return compressed
            }
            #expect(error == nil)
            total += Int(buffer.frameLength)
            if status == .error || status == .endOfStream || buffer.frameLength == 0 { break }
        }
        return total
    }

    @Test("WMV2 and WMA get the card, naming Windows Media and both codecs")
    func windowsMediaCard() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try fixture("lavf-wmv2-wmav2.asf", as: "clip.wmv", in: tree)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        #expect(media.sampleBufferPlayer == nil && media.showsCard)
        #expect(
            media.card.detailLabel.stringValue == "Windows Media · 64×48 · Windows Media Video · WMA"
        )
    }

    @Test("a .wma of WMA v2 plays in the core's player, the core decoding it")
    func playsWMA() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try fixture("lavf-wmav2.wma", as: "tone.wma", in: tree)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        let player = try #require(media.sampleBufferPlayer, "the core's player, not the card")
        #expect(!media.showsCard)
        #expect(view.headerView?.caption?.media?.facts == "WMA")
        media.togglePlayback()
        try await settleUntil(within: Self.budget) { player.currentSeconds > 0.5 }
        if player.currentSeconds < 1.8 {
            media.togglePlayback()
            #expect(!media.isPlaying)
        }
        #expect(player.audioError == nil, "the PCM was taken")
    }

    /// FFmpeg 9.1 decodes the fixture to 88 064 samples a channel, two frames of 2 048 dropped at the
    /// start, and times the first at 92.9 ms (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Output).
    @Test("the WMA's packets: PCM the renderer takes, end to end, as many samples as FFmpeg's")
    func wmaPackets() throws {
        let file = try ASFFile(
            source: FileByteSource(url: Self.fixtures.appending(path: "lavf-wmav2.wma"))
        )
        let prepared = try #require(SampleBufferPreparation.prepare(file, language: nil))
        let sound = try #require(prepared.audio)
        let format = try #require(sound.audio)
        #expect(format.formatID == MediaSampleFormat.code("lpcm") && format.channels == 2)
        #expect(prepared.sounds.map(\.codec) == ["WMA"] && prepared.sounds.allSatisfy(\.isDecodable))
        var demuxer = prepared.demuxer
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: sound.number) {
            packets.append(packet)
        }
        #expect(packets.reduce(0) { $0 + ($1.frameCount ?? 0) } == 88064)
        #expect(packets.first.map { abs(Double($0.time) / 1e9 - 4096.0 / 44100) < 1e-6 } == true)
        let gaps = zip(packets, packets.dropFirst()).filter { $0.time + ($0.duration ?? 0) != $1.time }
        #expect(gaps.isEmpty)
    }

    /// The fixture's format tag made WMA Pro's, which the core's reader refuses.
    @Test("WMA Pro keeps the card")
    func wmaProCard() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        var bytes = try Data(contentsOf: Self.fixtures.appending(path: "lavf-wmav2.wma"))
        let tag = Data([0x61, 0x01, 0x02, 0x00, 0x44, 0xAC, 0x00, 0x00])
        let found = try #require(bytes.range(of: tag))
        bytes[found.lowerBound] = 0x62
        let url = tree.root.appendingPathComponent("tone.wma")
        try bytes.write(to: url)
        let view = surface()
        try await show(url, on: view)
        let media = try #require(view.mediaView)
        #expect(media.sampleBufferPlayer == nil && media.showsCard)
        #expect(media.card.detailLabel.stringValue.hasPrefix("Windows Media · WMA Pro"))
    }

    @Test("the preparation: MPEG-4's format from the stream's own bytes, and the sound named")
    func preparation() throws {
        let file = try ASFFile(
            source: FileByteSource(url: Self.fixtures.appending(path: "lavf-mpeg4-mp3.asf"))
        )
        let prepared = try #require(SampleBufferPreparation.prepare(file, language: nil))
        #expect(
            prepared.video?.number == 1 && prepared.video?.video?.codec == MediaSampleFormat.code(
                "mp4v"
            )
        )
        #expect(prepared.audio?.number == 2)
        #expect(prepared.sounds.map(\.codec) == ["MP3"])
        #expect(prepared.statedDuration == 2.025)
        let refused = try ASFFile(
            source: FileByteSource(url: Self.fixtures.appending(path: "lavf-wmv2-wmav2.asf"))
        )
        #expect(SampleBufferPreparation.prepare(refused, language: nil) == nil)
    }
}
