import AppKit
import CoreMedia
import DirnexCore
import Foundation
import Testing
import VideoToolbox

@testable import Dirnex

/// An MPEG-2 Matroska file in Quick View, as a PAL one from mkvmerge was found getting the card: the
/// core had no format for `V_MPEG2`, though VideoToolbox decodes it. Its pixels are 16:15 and its
/// colours BT.470BG, and VideoToolbox reads neither from the headers, so both go on the format
/// description and have to come out on every picture the display layer is handed.
@Suite("Quick View MPEG-2")
@MainActor
struct QuickViewMPEG2Tests {
    private static let lumas = [40, 80, 120, 160, 200]

    private func movie(in tree: TempDirectory) throws -> URL {
        let url = tree.root.appendingPathComponent("pal.mkv")
        try MPEG2Fixtures.writeMovie(to: url, lumas: Self.lumas)
        return url
    }

    @Test("a PAL MPEG-2 Matroska file plays in the core's player rather than getting the card")
    func plays() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try movie(in: tree)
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
        #expect(media.sampleBufferPlayer?.displayLayer != nil, "the core's player, with a picture")
        #expect(!media.showsCard)
        #expect(view.headerView?.caption?.media?.facts == "720×576 · MPEG-2")
    }

    @Test("its pictures decode to the greys written, each shown 768 wide in PAL's colours")
    func picturesKeepTheirShapeAndColours() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let file = try MatroskaFile(source: FileByteSource(url: try movie(in: tree)))
        let preparation = try #require(SampleBufferPreparation.prepare(file, language: nil))
        let video = try #require(preparation.video)
        let pictures = try #require(SampleBufferPictures(description: video.description))
        var demuxer = preparation.demuxer
        var order = DecodedPictureOrder<CVImageBuffer>()
        var shown: [CMSampleBuffer] = []
        while true {
            if let picture = order.nextToShow() {
                try shown.append(#require(pictures.sampleBuffer(picture)))
            } else if order.wantsPacket {
                if let packet = try demuxer.next(track: video.number) {
                    order.add(packet)
                } else {
                    order.endOfTrack()
                }
            } else if let next = order.nextToDecode() {
                order.decoded(next.number, picture: pictures.decode(next.packet))
            } else {
                break
            }
        }
        try #require(shown.count == Self.lumas.count, "every picture decodes")
        for (sample, luma) in zip(shown, Self.lumas) {
            let image = try #require(CMSampleBufferGetImageBuffer(sample))
            #expect(
                Self.luma(of: image) == luma,
                "the grey written, so the decoder read the picture"
            )
            let description = try #require(CMSampleBufferGetFormatDescription(sample))
            let shape = CMVideoFormatDescriptionGetPresentationDimensions(
                description,
                usePixelAspectRatio: true,
                useCleanAperture: true
            )
            #expect(shape == CGSize(width: 768, height: 576))
            func named(_ key: CFString) -> String? {
                CMFormatDescriptionGetExtension(description, extensionKey: key) as? String
            }
            #expect(named(kCMFormatDescriptionExtension_ColorPrimaries) == "EBU_3213")
            #expect(named(kCMFormatDescriptionExtension_TransferFunction) == "ITU_R_709_2")
            #expect(named(kCMFormatDescriptionExtension_YCbCrMatrix) == "ITU_R_601_4")
        }
    }

    @Test("a colour code Core Video only has a placeholder for is left off the description")
    func placeholderCodesAreLeftOut() {
        let named = MediaSampleBridge.colourExtensions(.init(primaries: 5, transfer: 6, matrix: 6))
        #expect(named.count == 3)
        // BT.470M's primaries, BT.470BG's gamma and FCC's matrix: Core Video answers each with a name
        // like `YCbCrMatrix#4`.
        let placeholders = MediaSampleBridge.colourExtensions(
            .init(primaries: 4, transfer: 5, matrix: 4)
        )
        #expect(placeholders.isEmpty)
        #expect(MediaSampleBridge.colourExtensions(nil).isEmpty)
    }

    /// The picture's luma at its centre: the second byte of each pair in VideoToolbox's packed `2vuy`,
    /// or the first plane's byte in a planar format.
    private static func luma(of image: CVImageBuffer) -> Int {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        let (x, y) = (CVPixelBufferGetWidth(image) / 2, CVPixelBufferGetHeight(image) / 2)
        if CVPixelBufferIsPlanar(image) {
            let base = CVPixelBufferGetBaseAddressOfPlane(image, 0)?.assumingMemoryBound(
                to: UInt8.self
            )
            return Int(base?[y * CVPixelBufferGetBytesPerRowOfPlane(image, 0) + x] ?? 0)
        }
        let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self)
        return Int(base?[y * CVPixelBufferGetBytesPerRow(image) + x * 2 + 1] ?? 0)
    }
}
