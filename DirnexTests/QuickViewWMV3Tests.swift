import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// WMV3 in Quick View (PLAN.md §M44 ▸ Slice 4): VideoToolbox opens no session for VC-1, so the core
/// decodes it and the player shows its pictures as it shows VideoToolbox's. The file is the core's
/// `lavf-wmv3.wmv`, a minted VC-1 stream FFmpeg's muxer put in ASF (`scripts/generate_asf_fixtures.py`),
/// and every picture shown is held to FFmpeg's decode of the stream, byte for byte.
@Suite("Quick View WMV3")
@MainActor
struct QuickViewWMV3Tests {
    nonisolated private static let fixtures = URL(filePath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures")
    nonisolated private static let name = "lavf-wmv3.wmv"
    nonisolated private static let width = 50
    nonisolated private static let height = 38

    /// The fixture's preparation, read as Quick View reads it.
    nonisolated private static func preparation() throws -> SampleBufferPreparation? {
        let file = try ASFFile(source: FileByteSource(url: fixtures.appending(path: "ASF/\(name)")))
        return SampleBufferPreparation.prepare(file, language: nil)
    }

    /// FFmpeg's pictures of the stream the file repeats five times, each as Y, then Cb and Cr.
    nonisolated private static func reference() throws -> [[UInt8]] {
        let url = fixtures.appending(path: "VC1/p-simple.yuv.deflate")
        let raw = try (Data(contentsOf: url) as NSData).decompressed(using: .zlib) as Data
        let size = width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
        let pictures = stride(from: 0, to: raw.count, by: size).map { [UInt8](raw[$0..<$0 + size]) }
        return Array(repeating: pictures, count: 5).flatMap(\.self)
    }

    /// A shown picture's planes, packed as the reference's are; `nil` for a buffer of another kind or
    /// size.
    nonisolated static func planes(
        _ sample: CMSampleBuffer,
        width: Int,
        height: Int
    ) -> [UInt8]? {
        guard let image = CMSampleBufferGetImageBuffer(sample),
              CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
              CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height
        else { return nil }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let lumaBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
              let chromaBase = CVPixelBufferGetBaseAddressOfPlane(image, 1)
        else { return nil }
        let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
        let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
        let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
        let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        var planes: [UInt8] = []
        for y in 0..<height {
            planes += (0..<width).map { luma[y * lumaRow + $0] }
        }
        for offset in 0..<2 {
            for y in 0..<chromaHeight {
                planes += (0..<chromaWidth).map { chroma[y * chromaRow + 2 * $0 + offset] }
            }
        }
        return planes
    }

    @Test("it plays in the core's player rather than getting the card, every picture decoding")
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
        #expect(view.headerView?.caption?.media?.facts == "50×38 · Windows Media Video")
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

    @Test("every picture is FFmpeg's, byte for byte, at its time, in a small picture's colours")
    func everyPicture() throws {
        let preparation = try #require(try Self.preparation())
        let video = try #require(preparation.video)
        let format = try #require(video.video)
        #expect(MediaSampleBridge.canDecode(.video(format)))
        let stream = try #require(SampleBufferPictureStream(video))
        #expect(stream.decodesInCore, "VideoToolbox opens no session for VC-1")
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
            #expect(
                Self.planes(sample, width: Self.width, height: Self.height) == expected,
                "picture \(index)"
            )
            let description = try #require(CMSampleBufferGetFormatDescription(sample))
            func named(_ key: CFString) -> String? {
                CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
            }
            #expect(named(kCMFormatDescriptionExtension_ColorPrimaries) == "SMPTE_C")
            #expect(named(kCMFormatDescriptionExtension_YCbCrMatrix) == "ITU_R_601_4")
        }
    }

    @Test("after a seek to a later key picture, the pictures from it on are FFmpeg's")
    func afterASeek() throws {
        let preparation = try #require(try Self.preparation())
        let video = try #require(preparation.video)
        var demuxer = preparation.demuxer
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: video.number) {
            packets.append(packet)
        }
        #expect(
            packets.indices.filter { packets[$0].isKeyframe } == [
                0,
                4,
                8,
                12,
                16,
                20,
                24,
                28,
                32,
                36
            ]
        )
        let stream = try #require(SampleBufferPictureStream(video))
        var reading = packets.prefix(14).makeIterator()
        _ = stream.next { reading.next() }
        stream.reset()
        var rest = packets[20...].makeIterator()
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { rest.next() }) {
            shown.append(sample)
        }
        let reference = try Self.reference()
        try #require(shown.count == 20)
        for (offset, sample) in shown.enumerated() {
            #expect(
                Self.planes(sample, width: Self.width, height: Self.height) == reference[20 + offset],
                "picture \(20 + offset)"
            )
        }
    }

    @Test("a P-picture first after a seek gives nothing until the next key picture")
    func seekOffAKeyPicture() throws {
        let preparation = try #require(try Self.preparation())
        let video = try #require(preparation.video)
        var demuxer = preparation.demuxer
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: video.number) {
            packets.append(packet)
        }
        let stream = try #require(SampleBufferPictureStream(video))
        var rest = packets[21...].makeIterator()
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { rest.next() }) {
            shown.append(sample)
        }
        let first = try #require(shown.first)
        #expect(abs(CMSampleBufferGetPresentationTimeStamp(first).seconds - 0.96) < 0.001)
        #expect(shown.count == 16)
    }
}
