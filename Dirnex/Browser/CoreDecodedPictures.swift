import CoreMedia
import CoreVideo
import DirnexCore

/// The pictures of a track the core decodes where VideoToolbox opens no session: MPEG-4 Part 2 past the
/// simple profile (`MPEG4VisualDecoder`, PLAN.md §M43 ▸ Slice 4), WMV3 (`VC1VisualDecoder`, §M44 ▸
/// Slice 4), and MS-MPEG-4 v3 and WMV1 (`MSMPEG4VisualDecoder`, §M45 ▸ Slices 2 and 3). They come in
/// the buffers the display layer takes from VideoToolbox, so nothing after the decoder can tell them
/// apart.
///
/// Each picture is copied into a two-plane `420v` buffer from a pool, backed by an IOSurface Metal can
/// read, as the deinterlacer reads VideoToolbox's (``PictureDeinterlacer``). Every buffer carries the
/// colours and the pixel shape VideoToolbox would have put on its own from the format description, set
/// once on the pool. Measured 2026-12-09: a pool's propagated attachments come out on each buffer,
/// and a description made from the buffer presents a 64:45 picture of 720 × 576 at 1 024 × 576.
///
/// Used on the feed's queue alone, as ``SampleBufferPictures`` is.
final class CoreDecodedPictures {
    private enum Decoder {
        case mpeg4(MPEG4VisualDecoder)
        case vc1(VC1VisualDecoder)
        case msmpeg4(MSMPEG4VisualDecoder)
    }

    /// Where a picture is written: luma, its row bytes, chroma, its row bytes.
    private typealias Writer = (UnsafeMutableRawPointer, Int, UnsafeMutableRawPointer, Int) -> Void

    private let decoder: Decoder
    /// The pixel shape and colours, by the names Core Video gives a buffer's attachments, which are
    /// the names Core Media gives a description's extensions.
    private let attachments: [CFString: Any]
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    /// `nil` when the core does not decode `video`.
    init?(_ video: MediaSampleFormat.Video) {
        var shown = video
        if let decoder = MPEG4VisualDecoder(video) {
            self.decoder = .mpeg4(decoder)
            shown.colour = decoder.colour
        } else if let decoder = VC1VisualDecoder(video) {
            self.decoder = .vc1(decoder)
            shown.colour = decoder.colour
        } else if let decoder = MSMPEG4VisualDecoder(video) {
            self.decoder = .msmpeg4(decoder)
            shown.colour = decoder.colour
        } else {
            return nil
        }
        attachments = MediaSampleBridge.pictureExtensions(shown)
    }

    /// `packet` decoded now, or `nil` when it makes no picture, as a B-picture after a seek does.
    func decode(_ packet: MediaPacket) -> CVImageBuffer? {
        switch decoder {
        case let .mpeg4(decoder):
            guard let picture = decoder.decode(packet) else { return nil }
            return filled(width: picture.width, height: picture.height, by: picture.write)
        case let .vc1(decoder):
            guard let picture = decoder.decode(packet) else { return nil }
            return filled(width: picture.width, height: picture.height, by: picture.write)
        case let .msmpeg4(decoder):
            guard let picture = decoder.decode(packet) else { return nil }
            return filled(width: picture.width, height: picture.height, by: picture.write)
        }
    }

    /// Forget the reference pictures, for a seek.
    func reset() {
        switch decoder {
        case let .mpeg4(decoder): decoder.reset()
        case let .vc1(decoder): decoder.reset()
        case let .msmpeg4(decoder): decoder.reset()
        }
    }

    /// A buffer from the pool holding a `width` × `height` picture that `write` puts there.
    private func filled(width: Int, height: Int, by write: Writer) -> CVImageBuffer? {
        guard let buffer = buffer(width: width, height: height) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
        else { return nil }
        write(
            luma,
            CVPixelBufferGetBytesPerRowOfPlane(buffer, 0),
            chroma,
            CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        )
        return buffer
    }

    /// A buffer from the pool for a `width` × `height` picture, the pool made again when a layer of
    /// another size starts.
    private func buffer(width: Int, height: Int) -> CVPixelBuffer? {
        if pool == nil || poolWidth != width || poolHeight != height {
            let attributes: [CFString: Any] = [
                kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
                kCVPixelBufferWidthKey: width,
                kCVPixelBufferHeightKey: height,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
                kCVPixelBufferMetalCompatibilityKey: true,
                kCVBufferPropagatedAttachmentsKey: attachments as CFDictionary
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            (poolWidth, poolHeight) = (width, height)
        }
        var buffer: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess
        else { return nil }
        return buffer
    }
}
