import CoreMedia
import DirnexCore
import VideoToolbox

/// Decodes the picture of a file the core reads (PLAN.md §M42 ▸ Playback over a share), so the display
/// layer is handed finished pictures, in the order they are shown, rather than packets to decode.
///
/// The layer decoding an x265 episode itself dropped about one picture in nine. Measured 2026-12-07 over
/// 20 s of it, played in a window of its own that nothing covered and with every packet already in
/// memory: the window's own pixels changed with a gap over 60 ms 34 times, against 2 for AVPlayer on the
/// same 20 s remuxed to MP4, and the layer counted 55 dropped. Giving the packets decoding times, leaving
/// their lengths out, putting their times on the frame grid and leaving the sound out all changed
/// nothing. The same packets decoded here by VideoToolbox, and handed over as pictures in the order
/// they are shown, gave 1 such gap and none dropped. The episode's pictures are decoded up to fourteen
/// places ahead of where they are shown.
///
/// Used on the feed's queue alone, as the feed's other state is.
final class SampleBufferPictures {
    private let session: VTDecompressionSession
    private let description: CMFormatDescription
    /// The description of the pictures handed over, made again when a picture stops matching it.
    private var pictureDescription: CMVideoFormatDescription?

    /// `nil` when VideoToolbox opens no session for `description`; the layer then decodes the packets
    /// itself, as before. With `forMetal`, the pictures come on IOSurfaces Metal can read in place
    /// (``PictureDeinterlacer``), in the decoder's own pixel format still.
    init?(description: CMFormatDescription, forMetal: Bool = false) {
        let attributes: [CFString: Any]? = forMetal ? [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ] : nil
        var session: VTDecompressionSession?
        guard VTDecompressionSessionCreate(
            allocator: nil,
            formatDescription: description,
            decoderSpecification: nil,
            imageBufferAttributes: attributes as CFDictionary?,
            outputCallback: nil,
            decompressionSessionOut: &session
        ) == noErr, let session else { return nil }
        VTSessionSetProperty(
            session,
            key: kVTDecompressionPropertyKey_RealTime,
            value: kCFBooleanTrue
        )
        self.session = session
        self.description = description
    }

    deinit {
        VTDecompressionSessionInvalidate(session)
    }

    /// `packet` decoded now, or `nil` when it makes no picture, as a leading picture after a seek
    /// does. VideoToolbox gives each picture out as soon as it is decoded, in the file's order.
    func decode(_ packet: MediaPacket) -> CVImageBuffer? {
        guard let sample = MediaSampleBridge.sampleBuffer(
            packet,
            description: description,
            audio: nil
        )
        else { return nil }
        var picture: CVImageBuffer?
        let status = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sample,
            flags: [],
            infoFlagsOut: nil
        ) { status, _, image, _, _ in
            if status == noErr { picture = image }
        }
        guard status == noErr else { return nil }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        return picture
    }

    /// `image` as a sample buffer the display layer shows at `time` for `duration`, in nanoseconds.
    func sampleBuffer(_ image: CVImageBuffer, time: Int64, duration: Int64?) -> CMSampleBuffer? {
        if pictureDescription.map(
            { !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: image) }
        ) ?? true {
            pictureDescription = nil
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil,
                imageBuffer: image,
                formatDescriptionOut: &pictureDescription
            )
        }
        guard let pictureDescription else { return nil }
        var timing = CMSampleTimingInfo(
            duration: duration.map { CMTime(value: $0, timescale: 1_000_000_000) } ?? .invalid,
            presentationTimeStamp: CMTime(value: time, timescale: 1_000_000_000),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil,
            imageBuffer: image,
            formatDescription: pictureDescription,
            sampleTiming: &timing,
            sampleBufferOut: &sample
        ) == noErr else { return nil }
        return sample
    }
}
