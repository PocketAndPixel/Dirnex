import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// WMV3 with B-pictures in Quick View (PLAN.md §M44 ▸ Slice 5, app pass). The file is the core's
/// `lavf-wmv3-b.wmv`, FFmpeg's muxer over the minted `b-main-modes` stream five times
/// (`scripts/generate_asf_fixtures.py`), whose objects are timed in the order they are stored. The core
/// decodes them in that order, the demuxer times them as they are shown, and every picture shown is
/// held to FFmpeg's, byte for byte, at its time.
@Suite("Quick View WMV3 B-pictures")
@MainActor
struct QuickViewWMV3BidirectionalTests {
    nonisolated private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")
    nonisolated private static let name = "lavf-wmv3-b.wmv"
    nonisolated private static let width = 96
    nonisolated private static let height = 64

    nonisolated private static func preparation() throws -> SampleBufferPreparation? {
        let file = try ASFFile(source: FileByteSource(url: fixtures.appending(path: "ASF/\(name)")))
        return SampleBufferPreparation.prepare(file, language: nil)
    }

    /// FFmpeg's pictures of the stream, in the order they are shown, five times over.
    nonisolated private static func reference() throws -> [[UInt8]] {
        let url = fixtures.appending(path: "VC1/b-main-modes.yuv.deflate")
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let size = width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
        let pictures = stride(from: 0, to: raw.count, by: size).map { [UInt8](raw[$0..<$0 + size]) }
        return Array(repeating: pictures, count: 5).flatMap(\.self)
    }

    nonisolated private static func planes(_ sample: CMSampleBuffer) -> [UInt8]? {
        QuickViewWMV3Tests.planes(sample, width: width, height: height)
    }

    @Test("it plays in the core's player rather than getting the card")
    func plays() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("clip.wmv")
        try FileManager.default.copyItem(
            at: Self.fixtures.appending(path: "ASF/\(Self.name)"),
            to: url
        )
        let view = QuickViewPreviewView(
            backingColor: .black,
            header: .pinned,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        view.show(url, style: .default)
        view.setCaption(QuickViewCaption(name: url.lastPathComponent, position: 1, count: 1))
        try await settleUntil(within: .seconds(60)) { !view.flipGate.isLoading }
        let media = try #require(view.mediaView)
        let player = try #require(media.sampleBufferPlayer, "the core's player, not the card")
        #expect(player.displayLayer != nil && !media.showsCard)
        #expect(view.headerView?.caption?.media?.facts == "96×64 · Windows Media Video")
        media.togglePlayback()
        try await settleUntil(within: .seconds(60)) { player.currentSeconds > 0.5 }
        if player.currentSeconds < 1.4 {
            media.togglePlayback()
            #expect(!media.isPlaying)
        }
        if #available(macOS 14.4, *) {
            let metrics = try #require(
                await player.displayLayer?.sampleBufferRenderer.videoPerformanceMetrics
            )
            #expect(metrics.totalNumberOfFrames > 0)
            #expect(metrics.numberOfCorruptedFrames == 0)
        }
    }

    @Test("every picture is FFmpeg's, byte for byte, in the order and at the time it is shown")
    func everyPicture() throws {
        let preparation = try #require(try Self.preparation())
        let video = try #require(preparation.video)
        let format = try #require(video.video)
        #expect(MediaSampleBridge.canDecode(.video(format)))
        let stream = try #require(SampleBufferPictureStream(video))
        #expect(stream.decodesInCore)
        var demuxer = preparation.demuxer
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { try? demuxer.next(track: video.number) }) {
            shown.append(sample)
        }
        let reference = try Self.reference()
        try #require(shown.count == reference.count, "every picture is shown")
        for (index, (sample, expected)) in zip(shown, reference).enumerated() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            #expect(abs(time.seconds - Double(index) * 0.04) < 0.001, "picture \(index)")
            #expect(Self.planes(sample) == expected, "picture \(index)")
        }
    }

    @Test("after a seek, the pictures from the target on are FFmpeg's, at their times")
    func afterASeek() throws {
        let preparation = try #require(try Self.preparation())
        let video = try #require(preparation.video)
        let stream = try #require(SampleBufferPictureStream(video))
        var demuxer = preparation.demuxer
        var reading = 0
        _ = stream.next {
            reading += 1
            return reading < 30 ? try? demuxer.next(track: video.number) : nil
        }
        // The key picture before 2 s is shown at 1.8 s, and the B-picture stored after it is let go.
        try demuxer.seek(to: 2_000_000_000, keyTrack: video.number)
        stream.reset()
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { try? demuxer.next(track: video.number) }) {
            shown.append(sample)
        }
        let reference = try Self.reference()
        try #require(shown.count == 30)
        for (offset, sample) in shown.enumerated() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            #expect(abs(time.seconds - Double(50 + offset) * 0.04) < 0.001, "picture \(50 + offset)")
            #expect(Self.planes(sample) == reference[50 + offset], "picture \(50 + offset)")
        }
    }
}
