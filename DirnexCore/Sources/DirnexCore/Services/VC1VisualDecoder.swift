import Foundation
import VC1Video

/// A `WMV3` picture track decoded by the core (PLAN.md §M44 ▸ Slice 4): VC-1's simple and main
/// profiles, as Windows Media Video 9 wrote them. VideoToolbox opens no session for any VC-1 (§M44 ▸
/// Probed 2026-12-09), so the player asks it first only to find that out.
///
/// It takes the packets in the file's order and gives out each picture as it decodes it, which is the
/// order they are shown in: a sequence that may hold B-pictures, which the core decodes but this
/// player does not yet put in showing order, keeps the card (PLAN.md §M44 ▸ Slice 5).
///
/// Not `Sendable`: the decoder keeps its reference picture, so it is used on one queue.
public final class VC1VisualDecoder {
    private let decoder: VC1Decoder
    /// The colours to show the pictures in: the format's, else a guess by the picture's size, as
    /// VideoToolbox makes for a stream that states none. A WMV3 sequence header states none.
    public let colour: MediaSampleFormat.VideoColour

    /// The codec a WMV3 track's format carries, and the atom holding its sequence header (STRUCT_C,
    /// ST 421 Annex J) as the container gave it. No sample description names one, so the name is ours.
    public static let codec = MediaSampleFormat.code("WMV3")
    public static let sequenceAtom = "WMV3"

    /// A decoder for `format`, or `nil` when it is not `WMV3` with a sequence header, or the header
    /// names a tool the core does not decode or B-pictures (`decodes(_:)`).
    public init?(_ format: MediaSampleFormat.Video) {
        guard Self.decodes(format), let configuration = Self.configuration(format),
              let decoder = VC1Decoder(
                  width: format.width,
                  height: format.height,
                  configuration: configuration
              )
        else { return nil }
        self.decoder = decoder
        colour = format.colour ?? .resolved(nil, width: format.width, height: format.height)
            ?? .init(primaries: 1, transfer: 1, matrix: 1)
    }

    /// Whether the core decodes `format`: `WMV3` whose sequence uses only the tools the core reads, and
    /// no B-pictures.
    public static func decodes(_ format: MediaSampleFormat.Video) -> Bool {
        guard let configuration = configuration(format),
              let sequence = VC1Sequence(
                  width: format.width,
                  height: format.height,
                  configuration: configuration
              )
        else { return false }
        return sequence.unsupportedTool == nil && sequence.maximumBFrames == 0
    }

    /// The picture `packet` makes, or `nil` for one that makes none: a P-picture with no picture before
    /// it, as after a seek that lands off a key picture, or a header that does not read.
    public func decode(_ packet: MediaPacket) -> Picture? {
        decoder.decode([UInt8](packet.data)).map(Picture.init)
    }

    /// Forget the reference picture, for a seek.
    public func reset() {
        decoder.reset()
    }

    /// Pictures whose bits ran out or broke a code before their last macroblock, or that asked for
    /// intensity compensation, each given as the picture before.
    public var damagedPictures: Int {
        decoder.damagedPictures
    }

    private static func configuration(_ format: MediaSampleFormat.Video) -> [UInt8]? {
        guard format.codec == codec, format.width > 0, format.height > 0,
              let sequence = format.atoms[sequenceAtom]
        else { return nil }
        return [UInt8](sequence)
    }

    /// One decoded picture, in 4:2:0.
    public struct Picture: Sendable {
        fileprivate let planes: VC1Picture

        public var width: Int {
            planes.width
        }

        public var height: Int {
            planes.height
        }

        /// Writes the picture into a two-plane buffer laid out as Core Video's `420v` is: each luma row
        /// `lumaRowBytes` apart, and each chroma row `chromaRowBytes` apart as Cb and Cr pairs, the
        /// chroma half the width and height, rounded up.
        public func write(
            luma: UnsafeMutableRawPointer,
            lumaRowBytes: Int,
            chroma: UnsafeMutableRawPointer,
            chromaRowBytes: Int
        ) {
            planes.writeBiplanar(
                luma: luma,
                lumaRowBytes: lumaRowBytes,
                chroma: chroma,
                chromaRowBytes: chromaRowBytes
            )
        }

        /// The picture's three planes, each packed with no padding, for a test to compare.
        public var luma: [UInt8] {
            planes.luma
        }

        public var cb: [UInt8] {
            planes.cb
        }

        public var cr: [UInt8] {
            planes.cr
        }
    }
}
