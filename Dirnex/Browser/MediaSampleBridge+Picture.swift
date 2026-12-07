import CoreMedia
import CoreVideo
import DirnexCore

/// How a picture is to be shown, beside what it is coded as: the pixel shape and the colours a file
/// states and the decoder does not read for itself (`MediaSampleFormat.PixelAspectRatio`,
/// `VideoColour`). Measured 2026-12-08: VideoToolbox puts a format description's pixel aspect ratio
/// and colour codes on every picture it decodes, and `AVSampleBufferDisplayLayer` draws a picture
/// with a 16:15 ratio 768 wide where it drew the same 720 pixels at 720.
extension MediaSampleBridge {
    /// The format description extensions for `video`'s pixel shape and colours.
    static func pictureExtensions(_ video: MediaSampleFormat.Video) -> [CFString: Any] {
        var extensions = colourExtensions(video.colour)
        if let ratio = video.pixelAspectRatio {
            extensions[kCMFormatDescriptionExtension_PixelAspectRatio] = [
                kCMFormatDescriptionKey_PixelAspectRatioHorizontalSpacing: ratio.horizontal,
                kCMFormatDescriptionKey_PixelAspectRatioVerticalSpacing: ratio.vertical
            ] as CFDictionary
        }
        return extensions
    }

    /// `colour`'s codes by the names Core Media gives them. The core keeps to codes Core Video names
    /// (`VideoColour`), so a code it answers with a placeholder for is left out rather than passed on.
    static func colourExtensions(_ colour: MediaSampleFormat.VideoColour?) -> [CFString: Any] {
        guard let colour else { return [:] }
        func named(_ code: Int?, _ lookUp: (Int32) -> Unmanaged<CFString>?) -> CFString? {
            guard let code = code.flatMap(Int32.init(exactly:)),
                  let name = lookUp(code)?.takeUnretainedValue(),
                  !(name as String).contains("#")
            else { return nil }
            return name
        }
        var extensions: [CFString: Any] = [:]
        extensions[kCMFormatDescriptionExtension_ColorPrimaries] = named(
            colour.primaries,
            CVColorPrimariesGetStringForIntegerCodePoint
        )
        extensions[kCMFormatDescriptionExtension_TransferFunction] = named(
            colour.transfer,
            CVTransferFunctionGetStringForIntegerCodePoint
        )
        extensions[kCMFormatDescriptionExtension_YCbCrMatrix] = named(
            colour.matrix,
            CVYCbCrMatrixGetStringForIntegerCodePoint
        )
        return extensions
    }
}
