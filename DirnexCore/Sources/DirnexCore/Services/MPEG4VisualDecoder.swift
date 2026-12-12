import Foundation
import MPEG4Video

/// An `mp4v` picture track decoded by the core (PLAN.md §M43 ▸ Slice 4): MPEG-4 Part 2 past the simple
/// profile, as Xvid and DivX wrote most AVIs. VideoToolbox refuses a session for any of the advanced
/// simple profile's tools. Measured 2026-12-09 on Lavc streams: B-pictures, MPEG quantisation,
/// quarter-pel and interlacing were each refused with -8969, MPEG quantisation also under a simple
/// profile byte, while a simple-profile stream decoded. So the player asks VideoToolbox first and
/// decodes here only when no session opens.
///
/// It takes the packets in the file's order and gives out each picture as it decodes it, in that
/// order, as VideoToolbox does. The player puts them in showing order (`DecodedPictureOrder`).
///
/// Not `Sendable`: the decoder keeps its reference pictures, so it is used on one queue.
public final class MPEG4VisualDecoder {
    private let decoder: MPEG4Decoder
    /// The colours to show the pictures in: the format's, else what the visual object states with
    /// the rest guessed for a standard-definition picture, else BT.709, as VideoToolbox guesses for a
    /// larger one. Never `nil`, since no decoder of the system's is there to guess.
    public let colour: MediaSampleFormat.VideoColour

    /// A decoder for `format`, or `nil` when it is not `mp4v` with an `esds`, or its layer uses a tool
    /// the core does not read (`decodes(_:)`).
    public init?(_ format: MediaSampleFormat.Video) {
        guard let configuration = Self.configuration(format),
              let decoder = MPEG4Decoder(configuration: [UInt8](configuration))
        else { return nil }
        self.decoder = decoder
        colour = format.colour ?? .resolved(
            MPEG4Visual.statedColour(configuration: configuration),
            width: decoder.layer.width,
            height: decoder.layer.height
        ) ?? .init(primaries: 1, transfer: 1, matrix: 1)
    }

    /// Whether the core decodes `format`: `mp4v` whose layer uses only the tools the core reads.
    public static func decodes(_ format: MediaSampleFormat.Video) -> Bool {
        configuration(format).map { MPEG4Decoder.supports(configuration: [UInt8]($0)) } ?? false
    }

    /// The picture `packet` makes, or `nil` for one that makes none: a B-picture without both of its
    /// references, as after a seek, or a plane the decoder could not read.
    public func decode(_ packet: MediaPacket) -> Picture? {
        decoder.decode([UInt8](packet.data)).map(Picture.init)
    }

    /// Forget the reference pictures, for a seek: the B-pictures after the key picture the seek lands
    /// on belong to the group before, and give nothing rather than a mix of two places in the film.
    public func reset() {
        decoder.reset()
    }

    /// Macroblocks filled in from a reference picture because their packet was damaged.
    public var concealedMacroblocks: Int {
        decoder.concealedMacroblocks
    }

    private static func configuration(_ format: MediaSampleFormat.Video) -> Data? {
        guard format.codec == MediaSampleFormat.code("mp4v"), let esds = format.atoms["esds"] else {
            return nil
        }
        return MPEG4Visual.headers(esds: esds)
    }

    /// One decoded picture, in 4:2:0.
    public struct Picture: Sendable {
        fileprivate let planes: MPEG4Picture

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
