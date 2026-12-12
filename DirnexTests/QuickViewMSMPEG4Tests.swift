import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// MS-MPEG-4 v3 and WMV1 in Quick View (PLAN.md §M45 ▸ Slices 2 and 3): VideoToolbox opens no session
/// for either, so the core decodes them and the player shows their pictures as it shows VideoToolbox's.
/// The files are the core's `ffmpeg-p-112x80-q4` and `wmv1-ffmpeg-p-112x80-q4` fixtures, each one
/// stream FFmpeg's encoder wrote into an AVI and an ASF (`scripts/generate_msmpeg4_fixtures.py`), a key
/// picture and eleven P-pictures; the WMV1 one takes WMV1's header, scans, DC steps and escapes, which
/// v3's reading would miss. FFmpeg's inverse transform is not the core's, so each picture is held to
/// M43's bar against FFmpeg's decode: 50 dB in the worst plane, and no sample more than 3 apart.
@Suite("Quick View MS-MPEG-4 v3 and WMV1")
@MainActor
struct QuickViewMSMPEG4Tests {
    nonisolated private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(
            path: "DirnexCore/Tests/DirnexCoreTests/Fixtures/MSMPEG4"
        )
    nonisolated private static let width = 112
    nonisolated private static let height = 80
    /// Each fixture, and the facts the header gives it.
    nonisolated private static let names = [
        "ffmpeg-p-112x80-q4": "112×80 · MPEG-4 v3",
        "wmv1-ffmpeg-p-112x80-q4": "112×80 · Windows Media Video"
    ]

    /// The fixture's preparation in `container`, read as Quick View reads it.
    nonisolated private static func preparation(
        _ name: String,
        _ container: String
    ) throws -> SampleBufferPreparation? {
        let source = try FileByteSource(url: fixtures.appending(path: "\(name).\(container)"))
        if container == "avi" {
            return SampleBufferPreparation.prepare(try AVIFile(source: source), language: nil)
        }
        return SampleBufferPreparation.prepare(try ASFFile(source: source), language: nil)
    }

    /// FFmpeg's pictures of the stream, each as Y, then Cb and Cr.
    nonisolated private static func reference(_ name: String) throws -> [[UInt8]] {
        let url = fixtures.appending(path: "\(name).yuv.deflate")
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let size = width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
        return stride(from: 0, to: raw.count, by: size).map { [UInt8](raw[$0..<$0 + size]) }
    }

    /// The worst plane's peak signal to noise in decibels, and the largest difference.
    nonisolated private static func distance(_ ours: [UInt8], _ theirs: [UInt8]) -> (Double, Int) {
        let lumaSize = width * height, chromaSize = ((width + 1) / 2) * ((height + 1) / 2)
        let planes = [
            0..<lumaSize,
            lumaSize..<lumaSize + chromaSize,
            lumaSize + chromaSize..<ours.count
        ]
        var worst = Double.infinity, largest = 0
        for plane in planes {
            var sum = 0.0
            for index in plane {
                let difference = Int(ours[index]) - Int(theirs[index])
                sum += Double(difference * difference)
                largest = max(largest, abs(difference))
            }
            if sum > 0 { worst = min(worst, 10 * log10(65025 * Double(plane.count) / sum)) }
        }
        return (worst, largest)
    }

    @Test(
        "it plays in the core's player rather than getting the card",
        arguments: ["ffmpeg-p-112x80-q4", "wmv1-ffmpeg-p-112x80-q4"], ["avi", "asf"]
    )
    func plays(name: String, container: String) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("clip.\(container)")
        try FileManager.default.copyItem(
            at: Self.fixtures.appending(path: "\(name).\(container)"),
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
        #expect(view.headerView?.caption?.media?.facts == Self.names[name])
        media.togglePlayback()
        try await settleUntil(within: .seconds(60)) { player.currentSeconds > 0.2 }
        if player.isPlaying {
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

    @Test(
        "every picture is within M43's bar of FFmpeg's, a frame apart, in a small picture's colours",
        arguments: ["ffmpeg-p-112x80-q4", "wmv1-ffmpeg-p-112x80-q4"], ["avi", "asf"]
    )
    func everyPicture(name: String, container: String) throws {
        let preparation = try #require(try Self.preparation(name, container))
        let video = try #require(preparation.video)
        let format = try #require(video.video)
        #expect(MediaSampleBridge.canDecode(.video(format)))
        let stream = try #require(SampleBufferPictureStream(video))
        #expect(stream.decodesInCore, "VideoToolbox opens no session for MS-MPEG-4 v3 or WMV1")
        var demuxer = preparation.demuxer
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { try? demuxer.next(track: video.number) }) {
            shown.append(sample)
        }
        let reference = try Self.reference(name)
        try #require(shown.count == reference.count, "every picture is shown")
        let start = CMSampleBufferGetPresentationTimeStamp(shown[0]).seconds
        for (index, (sample, expected)) in zip(shown, reference).enumerated() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample).seconds
            #expect(abs(time - start - Double(index) * 0.04) < 0.002, "picture \(index)")
            let planes = try #require(
                QuickViewWMV3Tests.planes(sample, width: Self.width, height: Self.height),
                "picture \(index)"
            )
            let (decibels, largest) = Self.distance(planes, expected)
            #expect(decibels >= 50 && largest <= 3, "picture \(index): \(decibels) dB, \(largest)")
            let description = try #require(CMSampleBufferGetFormatDescription(sample))
            func named(_ key: CFString) -> String? {
                CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
            }
            #expect(named(kCMFormatDescriptionExtension_ColorPrimaries) == "SMPTE_C")
            #expect(named(kCMFormatDescriptionExtension_YCbCrMatrix) == "ITU_R_601_4")
        }
    }
}
