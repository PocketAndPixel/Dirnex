import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// MPEG-4 Part 2 past the simple profile in Quick View (PLAN.md §M43 ▸ Slice 4): VideoToolbox opens no
/// session for B-pictures or MPEG quantisation, so the core decodes them and the player shows its
/// pictures as it shows VideoToolbox's. The stream is libavcodec's, with both tools, in an AVI as Xvid's
/// tools write one and in a Matroska file as mkvmerge does (`MPEG4Fixtures`), and every picture shown
/// is held to FFmpeg's.
@Suite("Quick View MPEG-4 Part 2")
@MainActor
struct QuickViewMPEG4Tests {
    enum Container: String, CaseIterable {
        case avi
        case mkv

        nonisolated func write(to url: URL, _ clip: MPEG4Fixtures.Clip = .bidirectional) throws {
            switch self {
            case .avi: try MPEG4Fixtures.writeAVI(to: url, clip)
            case .mkv: try MPEG4Fixtures.writeMatroska(to: url, clip)
            }
        }

        nonisolated func prepare(_ url: URL) throws -> SampleBufferPreparation? {
            let source = try FileByteSource(url: url)
            return switch self {
            case .avi: SampleBufferPreparation.prepare(try AVIFile(source: source), language: nil)
            case .mkv: SampleBufferPreparation.prepare(
                    try MatroskaFile(source: source),
                    language: nil
                )
            }
        }
    }

    private func movie(_ container: Container, in tree: TempDirectory) throws -> URL {
        let url = tree.root.appendingPathComponent("clip.\(container.rawValue)")
        try container.write(to: url)
        return url
    }

    @Test(
        "it plays in the core's player rather than getting the card",
        arguments: Container.allCases
    )
    func plays(container: Container) async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try movie(container, in: tree)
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
        #expect(view.headerView?.caption?.media?.facts == "96×64 · MPEG-4")
        media.togglePlayback()
        try await settleUntil(within: .seconds(60)) { player.currentSeconds > 0.5 }
        media.togglePlayback()
        if #available(macOS 14.4, *) {
            let metrics = try #require(
                await player.displayLayer?.sampleBufferRenderer.videoPerformanceMetrics
            )
            #expect(metrics.totalNumberOfFrames > 0)
            #expect(metrics.numberOfCorruptedFrames == 0)
        }
    }

    @Test(
        "every picture is FFmpeg's, in showing order and at its time, in NTSC's colours",
        arguments: Container.allCases
    )
    func everyPicture(container: Container) throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let preparation = try #require(try container.prepare(try movie(container, in: tree)))
        let video = try #require(preparation.video)
        let format = try #require(video.video)
        #expect(MediaSampleBridge.canDecode(.video(format)))
        let stream = try #require(SampleBufferPictureStream(video))
        #expect(stream.decodesInCore, "VideoToolbox opens no session for B-pictures")
        var demuxer = preparation.demuxer
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { try? demuxer.next(track: video.number) }) {
            shown.append(sample)
        }
        let reference = try MPEG4Fixtures.pictures()
        try #require(shown.count == reference.count, "every picture is shown")
        for (index, (sample, expected)) in zip(shown, reference).enumerated() {
            let time = CMSampleBufferGetPresentationTimeStamp(sample)
            #expect(abs(time.seconds - Double(MPEG4Fixtures.time(index)) / 1e9) < 0.001)
            let image = try #require(CMSampleBufferGetImageBuffer(sample))
            let distance = Distance(image, expected)
            #expect(
                distance.decibels >= 50 && distance.largest <= 3,
                "picture \(index): \(distance)"
            )
            let description = try #require(CMSampleBufferGetFormatDescription(sample))
            func named(_ key: CFString) -> String? {
                CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
            }
            #expect(named(kCMFormatDescriptionExtension_ColorPrimaries) == "SMPTE_C")
            #expect(named(kCMFormatDescriptionExtension_TransferFunction) == "ITU_R_709_2")
            #expect(named(kCMFormatDescriptionExtension_YCbCrMatrix) == "ITU_R_601_4")
        }
    }

    @Test("after a seek to the second key picture, the pictures from it on are FFmpeg's")
    func afterASeek() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let preparation = try #require(try Container.mkv.prepare(try movie(.mkv, in: tree)))
        let video = try #require(preparation.video)
        var demuxer = preparation.demuxer
        var packets: [MediaPacket] = []
        while let packet = try demuxer.next(track: video.number) {
            packets.append(packet)
        }
        let key = try #require(packets.indices.dropFirst().first { packets[$0].isKeyframe })
        let stream = try #require(SampleBufferPictureStream(video))
        var reading = packets.prefix(key + 3).makeIterator()
        _ = stream.next { reading.next() }
        stream.reset()
        var rest = packets[key...].makeIterator()
        var shown: [CMSampleBuffer] = []
        while let sample = stream.next(reading: { rest.next() }) {
            shown.append(sample)
        }
        let reference = try MPEG4Fixtures.pictures()
        let first = try #require(shown.first)
        let start = Int(
            (CMSampleBufferGetPresentationTimeStamp(first).seconds * 24000 / 1001).rounded()
        )
        let keyShown = try MPEG4Fixtures.stream().showing[key]
        #expect(
            start == keyShown,
            "the B-pictures before the key picture lean on the group before, and are left out"
        )
        try #require(shown.count == reference.count - start)
        for (offset, sample) in shown.enumerated() {
            let image = try #require(CMSampleBufferGetImageBuffer(sample))
            let distance = Distance(image, reference[start + offset])
            #expect(distance.decibels >= 50, "picture \(start + offset): \(distance)")
        }
    }

    /// How far a two-plane `420v` picture is from FFmpeg's: the worst plane's peak signal to noise in
    /// dB, and the largest difference of any sample.
    struct Distance: CustomStringConvertible {
        var decibels = Double.infinity
        var largest = 0

        init(_ image: CVImageBuffer, _ expected: MPEG4Fixtures.Picture) {
            CVPixelBufferLockBaseAddress(image, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
            let (width, height) = (MPEG4Fixtures.width, MPEG4Fixtures.height)
            guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                  CVPixelBufferGetWidth(image) == width, CVPixelBufferGetHeight(image) == height,
                  let lumaBase = CVPixelBufferGetBaseAddressOfPlane(image, 0),
                  let chromaBase = CVPixelBufferGetBaseAddressOfPlane(image, 1)
            else {
                decibels = 0
                largest = 255
                return
            }
            let lumaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 0)
            let chromaRow = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
            let luma = lumaBase.assumingMemoryBound(to: UInt8.self)
            let chroma = chromaBase.assumingMemoryBound(to: UInt8.self)
            var planes: [[(UInt8, UInt8)]] = [[], [], []]
            for y in 0..<height {
                for x in 0..<width {
                    planes[0].append((luma[y * lumaRow + x], expected.luma[y * width + x]))
                }
            }
            for y in 0..<height / 2 {
                for x in 0..<width / 2 {
                    planes[1].append((chroma[y * chromaRow + 2 * x], expected.cb[y * width / 2 + x]))
                    planes[2].append(
                        (chroma[y * chromaRow + 2 * x + 1], expected.cr[y * width / 2 + x])
                    )
                }
            }
            for plane in planes {
                var squares = 0
                for (actual, wanted) in plane {
                    let difference = abs(Int(actual) - Int(wanted))
                    squares += difference * difference
                    largest = max(largest, difference)
                }
                guard squares > 0 else { continue }
                let error = Double(squares) / Double(plane.count)
                decibels = min(decibels, 10 * log10(255 * 255 / error))
            }
        }

        var description: String {
            "\(decibels) dB, largest \(largest)"
        }
    }
}
