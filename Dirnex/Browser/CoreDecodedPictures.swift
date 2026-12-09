import CoreMedia
import CoreVideo
import DirnexCore

/// The pictures of a track the core decodes where VideoToolbox opens no session (PLAN.md §M43 ▸
/// Slice 4): MPEG-4 Part 2 past the simple profile (`MPEG4VisualDecoder`). They come in the buffers the
/// display layer takes from VideoToolbox, so nothing after the decoder can tell them apart.
///
/// Each picture is copied into a two-plane `420v` buffer from a pool, backed by an IOSurface Metal can
/// read, as the deinterlacer reads VideoToolbox's (``PictureDeinterlacer``). Every buffer carries the
/// colours and the pixel shape VideoToolbox would have put on its own from the format description, set
/// once on the pool. Measured 2026-12-09: a pool's propagated attachments come out on each buffer,
/// and a description made from the buffer presents a 64:45 picture of 720 × 576 at 1 024 × 576.
///
/// Used on the feed's queue alone, as ``SampleBufferPictures`` is.
final class CoreDecodedPictures {
    private let decoder: MPEG4VisualDecoder
    /// The pixel shape and colours, by the names Core Video gives a buffer's attachments, which are
    /// the names Core Media gives a description's extensions.
    private let attachments: [CFString: Any]
    private var pool: CVPixelBufferPool?
    private var poolWidth = 0
    private var poolHeight = 0

    /// `nil` when the core does not decode `video`.
    init?(_ video: MediaSampleFormat.Video) {
        guard let decoder = MPEG4VisualDecoder(video) else { return nil }
        self.decoder = decoder
        var shown = video
        shown.colour = decoder.colour
        attachments = MediaSampleBridge.pictureExtensions(shown)
    }

    /// `packet` decoded now, or `nil` when it makes no picture, as a B-picture after a seek does.
    func decode(_ packet: MediaPacket) -> CVImageBuffer? {
        guard let picture = decoder.decode(packet),
              let buffer = buffer(width: picture.width, height: picture.height)
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let luma = CVPixelBufferGetBaseAddressOfPlane(buffer, 0),
              let chroma = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)
        else { return nil }
        picture.write(
            luma: luma,
            lumaRowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 0),
            chroma: chroma,
            chromaRowBytes: CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
        )
        return buffer
    }

    /// Forget the reference pictures, for a seek.
    func reset() {
        decoder.reset()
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
