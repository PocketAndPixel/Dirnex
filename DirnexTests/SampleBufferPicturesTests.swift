import CoreMedia
import DirnexCore
import Foundation
import Testing
import VideoToolbox

@testable import Dirnex

/// The core's player decodes its pictures itself and hands the display layer finished ones in the
/// order they are shown (PLAN.md §M42 ▸ Playback over a share). VideoToolbox's H.264 encoder writes
/// B-frames (`AVIFixtures`), so its pictures come out of the decoder in another order than they are
/// shown, which is what this holds the feed's way of playing them to.
@Suite("Pictures decoded for the display layer")
struct SampleBufferPicturesTests {
    @Test("an AVI with B-frames comes out whole, in time order, each picture a step brighter")
    func showingOrder() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("clip.avi")
        let h264 = try AVIFixtures.writeMovie(to: url, seconds: 2, sound: false)
        let frames = h264.pictures.map(\.frame)
        try #require(
            frames != frames.sorted(),
            "the encoder wrote B-frames, or this measures nothing"
        )
        let file = try AVIFile(source: FileByteSource(url: url))
        let index = try file.index()
        let stream = file.streams[0]
        let first = try index.entries(0).first { $0.size > 0 }.map(file.read)
        let format = try #require(stream.sampleFormat(firstFrame: first))
        let description = try #require(MediaSampleBridge.formatDescription(format))
        let pictures = try #require(SampleBufferPictures(description: description))
        var demuxer = try AVIDemuxer(file: file, index: index, streams: [stream])
        var order = DecodedPictureOrder<CVImageBuffer>()
        var decodedInFileOrder: [Int64] = []
        var shown: [(time: Int64, light: Int)] = []
        while true {
            if let picture = order.nextToShow() {
                let sample = try #require(pictures.sampleBuffer(
                    picture.picture,
                    time: picture.time,
                    duration: picture.duration
                ))
                #expect(CMSampleBufferGetPresentationTimeStamp(sample).value == picture.time)
                #expect(CMSampleBufferGetImageBuffer(sample) != nil)
                shown.append((picture.time, Self.light(of: picture.picture)))
            } else if order.wantsPacket {
                if let packet = try demuxer.next(track: 0) {
                    order.add(packet)
                } else {
                    order.endOfTrack()
                }
            } else if let next = order.nextToDecode() {
                let picture = pictures.decode(next.packet)
                #expect(picture != nil, "every picture decodes")
                if picture != nil { decodedInFileOrder.append(next.packet.time) }
                order.decoded(next.number, picture: picture)
            } else {
                break
            }
        }
        #expect(
            decodedInFileOrder != decodedInFileOrder.sorted(),
            "the decoder gave them out of order"
        )
        #expect(shown.count == 50)
        #expect(shown.map(\.time) == (0..<50).map { Int64($0) * 40_000_000 })
        #expect(
            shown.map(\.light) == shown.map(\.light).sorted(),
            "each frame's background a step up"
        )
        #expect(
            Set(shown.map(\.light)).count > 25,
            "the backgrounds differ, or the order says nothing"
        )
    }

    /// The top-left sample of the picture's brightness: its first plane's first byte.
    private static func light(of picture: CVImageBuffer) -> Int {
        CVPixelBufferLockBaseAddress(picture, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(picture, .readOnly) }
        let base = CVPixelBufferIsPlanar(picture)
            ? CVPixelBufferGetBaseAddressOfPlane(picture, 0)
            : CVPixelBufferGetBaseAddress(picture)
        return Int(base?.assumingMemoryBound(to: UInt8.self).pointee ?? 0)
    }
}
