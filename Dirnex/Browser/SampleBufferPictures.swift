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
    /// What decodes the packets: VideoToolbox, or the core where VideoToolbox opens no session
    /// (PLAN.md §M43 ▸ Slice 4).
    private enum Decoder {
        case system(VTDecompressionSession)
        case core(CoreDecodedPictures)
    }

    private let decoder: Decoder
    private let description: CMFormatDescription
    /// The description of the pictures handed over, made again when a picture stops matching it.
    private var pictureDescription: CMVideoFormatDescription?

    /// `nil` when VideoToolbox opens no session for `description` and the core does not decode `video`,
    /// the track's format; the layer then decodes the packets itself, as before. With `forMetal`,
    /// VideoToolbox's pictures come on IOSurfaces Metal can read in place (``PictureDeinterlacer``), in
    /// the decoder's own pixel format still. The core's always do.
    init?(
        description: CMFormatDescription,
        video: MediaSampleFormat.Video? = nil,
        forMetal: Bool = false
    ) {
        if let session = Self.session(description, forMetal: forMetal) {
            decoder = .system(session)
        } else if let video, let core = CoreDecodedPictures(video) {
            decoder = .core(core)
        } else {
            return nil
        }
        self.description = description
    }

    deinit {
        if case let .system(session) = decoder { VTDecompressionSessionInvalidate(session) }
    }

    /// A VideoToolbox session for `description`, or `nil` when none opens.
    private static func session(
        _ description: CMFormatDescription,
        forMetal: Bool
    ) -> VTDecompressionSession? {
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
        return session
    }

    /// Whether the core decodes the pictures, VideoToolbox having opened no session for them.
    var decodesInCore: Bool {
        if case .core = decoder { true } else { false }
    }

    /// Forget the pictures the decoder keeps, for a seek. VideoToolbox needs nothing: it starts
    /// again at the key frame a seek lands on.
    func reset() {
        if case let .core(core) = decoder { core.reset() }
    }

    /// `packet` decoded now, or `nil` when it makes no picture, as a leading picture after a seek
    /// does. VideoToolbox and the core each give a picture out as soon as it is decoded, in the
    /// file's order.
    func decode(_ packet: MediaPacket) -> CVImageBuffer? {
        switch decoder {
        case let .system(session): decode(packet, with: session)
        case let .core(core): core.decode(packet)
        }
    }

    private func decode(_ packet: MediaPacket, with session: VTDecompressionSession) -> CVImageBuffer? {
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
