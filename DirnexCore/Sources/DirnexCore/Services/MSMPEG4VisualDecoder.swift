import Foundation
import VC1Video

/// A picture track of Microsoft's MPEG-4 version 3 or of WMV1 decoded by the core (PLAN.md §M45 ▸
/// Slices 2 and 3): the picture of ASF files tagged `MP43` and of AVI files tagged DivX 3 and its other
/// names (`AVIVideoCodec.msmpeg4v3`), and of ASF and AVI files tagged `WMV1`. VideoToolbox opens no
/// session for either (-12906, probed 2026-12-11), so the player asks it first only to find that out.
///
/// It has no B-pictures, so its pictures come out in the order the packets go in, which is the order
/// they are shown.
///
/// Not `Sendable`: the decoder keeps its reference picture, so it is used on one queue.
public final class MSMPEG4VisualDecoder {
    private let decoder: MSMPEG4Decoder
    /// The colours to show the pictures in: the format's, else a guess by the picture's size, as
    /// VideoToolbox makes for a stream that states none. Nothing in an MS-MPEG-4 stream states them.
    public let colour: MediaSampleFormat.VideoColour

    /// The codec a version 3 track's format carries, whatever name its container used: FFmpeg's
    /// encoder tags its streams `MP43`, and so does the ASF sample on this Mac.
    public static let codecName: StaticString = "MP43"
    public static let codec = MediaSampleFormat.code(codecName)
    /// The codec a WMV1 track's format carries.
    public static let wmv1CodecName: StaticString = "WMV1"
    public static let wmv1Codec = MediaSampleFormat.code(wmv1CodecName)

    /// A decoder for `format`, or `nil` when it is not MS-MPEG-4 v3 or WMV1 of a size the decoder
    /// takes.
    public init?(_ format: MediaSampleFormat.Video) {
        guard let version = Self.version(format.codec),
              let decoder = MSMPEG4Decoder(
                  width: format.width,
                  height: format.height,
                  version: version
              )
        else { return nil }
        self.decoder = decoder
        colour = format.colour ?? .resolved(nil, width: format.width, height: format.height)
            ?? .init(primaries: 1, transfer: 1, matrix: 1)
    }

    /// Whether the core decodes `format`: MS-MPEG-4 v3 or WMV1 of a size the decoder takes.
    public static func decodes(_ format: MediaSampleFormat.Video) -> Bool {
        version(format.codec) != nil && (1...8192).contains(format.width)
            && (1...8192).contains(format.height)
    }

    /// The version a format's codec names, or `nil` for any other codec.
    static func version(_ code: UInt32) -> MSMPEG4Version? {
        switch code {
        case codec: .v3
        case wmv1Codec: .wmv1
        default: nil
        }
    }

    /// The picture `packet` makes, or `nil` for one that makes none: a P-picture with no key picture
    /// before it, as after a seek that lands off one, an empty packet for a dropped picture, or a header
    /// that does not read.
    public func decode(_ packet: MediaPacket) -> VC1VisualDecoder.Picture? {
        decoder.decode([UInt8](packet.data)).map(VC1VisualDecoder.Picture.init)
    }

    /// Forget the reference picture, for a seek.
    public func reset() {
        decoder.reset()
    }

    /// Pictures whose bits ran out or broke a code before their last macroblock
    /// (`MSMPEG4Decoder.damagedPictures`).
    public var damagedPictures: Int {
        decoder.damagedPictures
    }
}
