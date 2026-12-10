import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// WMV3's main-profile tools in Quick View (PLAN.md §M44 ▸ Slice 5, app pass): overlap smoothing,
/// range reduction, intensity compensation, and DQUANT 1 and 2. The player has taken them since the
/// core pass, which stopped `VC1Sequence.unsupportedTool` naming them. Each file is a minted VC-1
/// stream FFmpeg's muxer put in ASF once (`scripts/generate_asf_fixtures.py`), and every picture shown
/// is held to the stream's reference, byte for byte: for range reduction and DQUANT 2 that is the
/// standard's picture, which FFmpeg 9.1 decodes otherwise (docs/VC1-VIDEO.md ▸ Main-profile tools).
@Suite("Quick View WMV3 main-profile tools")
@MainActor
struct QuickViewWMV3ToolsTests {
    struct Clip: Sendable, CustomTestStringConvertible {
        let file: String
        let stream: String
        let width: Int
        let height: Int

        var testDescription: String {
            file
        }
    }

    nonisolated static let clips = [
        // Overlap, RANGERED with every RANGEREDFRM 0, and BI-pictures under MAXBFRAMES 7.
        Clip(file: "lavf-wmv3-bi.wmv", stream: "b-main-bi", width: 64, height: 48),
        // Range-reduced I- and P-pictures, and intensity compensation in one of them.
        Clip(file: "lavf-wmv3-range.wmv", stream: "p-main-range", width: 64, height: 48),
        Clip(file: "lavf-wmv3-dquant.wmv", stream: "p-main-dquant", width: 64, height: 48),
        Clip(file: "lavf-wmv3-dquant2.wmv", stream: "p-main-dquant2", width: 50, height: 38)
    ]

    nonisolated private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")

    nonisolated private static func preparation(_ clip: Clip) throws -> SampleBufferPreparation? {
        let file = try ASFFile(
            source: FileByteSource(url: fixtures.appending(path: "ASF/\(clip.file)"))
        )
        return SampleBufferPreparation.prepare(file, language: nil)
    }

    /// The stream's reference pictures, in the order they are shown.
    nonisolated private static func reference(_ clip: Clip) throws -> [[UInt8]] {
        let url = fixtures.appending(path: "VC1/\(clip.stream).yuv.deflate")
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let size = clip.width * clip.height + 2 * ((clip.width + 1) / 2) * ((clip.height + 1) / 2)
        return stride(from: 0, to: raw.count, by: size).map { [UInt8](raw[$0..<$0 + size]) }
    }

    @Test("each plays in the core's player rather than getting the card", arguments: clips)
    func plays(_ clip: Clip) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("clip.wmv")
        try FileManager.default.copyItem(
            at: Self.fixtures.appending(path: "ASF/\(clip.file)"),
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
        #expect(
            view.headerView?.caption?.media?.facts == "\(clip.width)×\(clip.height) · Windows Media Video"
        )
        media.togglePlayback()
        try await settleUntil(within: .seconds(60)) { player.currentSeconds > 0.2 }
        if #available(macOS 14.4, *) {
            let metrics = try #require(
                await player.displayLayer?.sampleBufferRenderer.videoPerformanceMetrics
            )
            #expect(metrics.totalNumberOfFrames > 0)
            #expect(metrics.numberOfCorruptedFrames == 0)
        }
    }

    @Test(
        "every picture is the reference's, byte for byte, in the order and at the time it is shown",
        arguments: clips
    )
    func everyPicture(_ clip: Clip) throws {
        let preparation = try #require(try Self.preparation(clip))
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
        let reference = try Self.reference(clip)
        try #require(shown.count == reference.count, "every picture is shown")
        for (index, (sample, expected)) in zip(shown, reference).enumerated() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            #expect(abs(time.seconds - Double(index) * 0.04) < 0.001, "picture \(index)")
            #expect(
                QuickViewWMV3Tests.planes(sample, width: clip.width, height: clip.height) == expected,
                "picture \(index)"
            )
        }
    }
}
