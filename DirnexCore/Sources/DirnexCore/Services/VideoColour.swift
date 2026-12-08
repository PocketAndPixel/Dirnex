import Foundation

extension MediaSampleFormat {
    /// A picture's colours as ITU-T H.273 code points, the numbers MPEG-2's sequence display extension
    /// and MPEG-4 Part 2's visual object use too, each `nil` where nothing says, which leaves it to the
    /// decoder.
    ///
    /// For the MPEG codecs the decoder's guess is wrong for standard definition. Measured 2026-12-08 on
    /// a PAL MPEG-2 Matroska file whose sequence display extension states BT.470BG for all three:
    /// VideoToolbox read none of it, tagged every picture BT.709 with `ColorInfoGuessedBy`, and kept
    /// the codes given on the format description instead (EBU 3213, BT.601).
    ///
    /// Of the codes MPEG-2's tables define (§6.3.6), only those Core Video names are kept. Its
    /// `…GetStringForIntegerCodePoint` functions answer a placeholder such as `YCbCrMatrix#5` for the
    /// rest, which no renderer reads, so a stated code that means the same as a named one becomes that
    /// one: BT.470BG's matrix is BT.601's, and SMPTE 240M's primaries are SMPTE C's.
    public struct VideoColour: Equatable, Sendable {
        public var primaries: Int?
        public var transfer: Int?
        public var matrix: Int?

        public init(primaries: Int?, transfer: Int?, matrix: Int?) {
            self.primaries = primaries
            self.transfer = transfer
            self.matrix = matrix
        }

        /// Codes a bitstream states, as Core Video names them. A transfer stated as BT.470's gamma
        /// (4 or 5) is shown on the BT.709 curve, as players show every standard-definition picture.
        init(statedPrimaries primaries: Int, transfer: Int, matrix: Int) {
            self.primaries = switch primaries {
            case 1, 5, 6: primaries
            case 7: 6
            default: nil
            }
            self.transfer = switch transfer {
            case 1, 6, 7, 8: transfer
            case 4, 5: 6
            default: nil
            }
            self.matrix = switch matrix {
            case 1, 6, 7: matrix
            case 4, 5: 6
            default: nil
            }
        }

        /// What a standard-definition picture's colours are taken to be when nothing says, as mpv
        /// takes them: BT.601's matrix and curve, with PAL's primaries for 576 and 288 lines and NTSC's
        /// otherwise. A picture 1 280 wide or over 576 high gets `nil`, leaving the decoder's guess of
        /// BT.709, which is right for it.
        static func standardDefinition(width: Int, height: Int) -> VideoColour? {
            guard width < 1280, height <= 576, width > 0, height > 0 else { return nil }
            return VideoColour(
                primaries: height == 576 || height == 288 ? 5 : 6,
                transfer: 6,
                matrix: 6
            )
        }

        /// `stated` with whatever it leaves out guessed for a `width` × `height` picture.
        static func resolved(_ stated: VideoColour?, width: Int, height: Int) -> VideoColour? {
            let guess = standardDefinition(width: width, height: height)
            let colour = VideoColour(
                primaries: stated?.primaries ?? guess?.primaries,
                transfer: stated?.transfer ?? guess?.transfer,
                matrix: stated?.matrix ?? guess?.matrix
            )
            return colour == VideoColour(primaries: nil, transfer: nil, matrix: nil) ? nil : colour
        }
    }
}

/// MPEG-1 and MPEG-2 video's sequence header and the extensions after it (ISO/IEC 13818-2 §6.2.2), as
/// far as a player needs what VideoToolbox does not read itself.
///
/// The decoder needs nothing else. Measured 2026-12-08 on a PAL MPEG-2 Matroska file from mkvmerge 15:
/// every key frame starts with the sequence header, and `mp2v` with no configuration decoded every
/// picture. With the headers cut out of the frames, the picture changed, and an `esds` holding the
/// track's private data did not change it back, so the decoder reads the headers in the frames alone.
enum MPEGVideoSequence {
    static let sequenceHeaderCode: UInt8 = 0xB3
    static let extensionCode: UInt8 = 0xB5
    static let pictureCode: UInt8 = 0x00

    /// Whether `data` holds a sequence header.
    static func holdsSequenceHeader(_ data: Data?) -> Bool {
        guard let data else { return false }
        let bytes = [UInt8](data.prefix(4096))
        return MPEG4Visual.startCodes(bytes).contains { bytes[$0 + 3] == sequenceHeaderCode }
    }

    /// Whether the sequence extension says every picture is progressive (`progressive_sequence`,
    /// §6.3.5), or `nil` when there is none before the first picture. MPEG-1 has none.
    static func progressiveSequence(_ data: Data?) -> Bool? {
        guard let data else { return nil }
        let bytes = [UInt8](data.prefix(4096))
        for start in MPEG4Visual.startCodes(bytes) {
            let code = bytes[start + 3]
            if code == pictureCode { return nil }
            // The extension's identifier, 1 for the sequence extension, then eight bits of profile
            // and level and the flag.
            guard code == extensionCode, start + 5 < bytes.count, bytes[start + 4] >> 4 == 1
            else { continue }
            return bytes[start + 5] >> 3 & 1 == 1
        }
        return nil
    }

    /// The colours the sequence display extension states (§6.3.6), as Core Video names them, or `nil`
    /// when it describes none or there is none before the first picture. MPEG-1 has no extensions.
    static func statedColour(_ data: Data?) -> MediaSampleFormat.VideoColour? {
        guard let data else { return nil }
        let bytes = [UInt8](data.prefix(4096))
        for start in MPEG4Visual.startCodes(bytes) {
            let code = bytes[start + 3]
            if code == pictureCode { return nil }
            // The extension's identifier is its first four bits, 2 for sequence display; then three
            // bits of video format and the flag saying the colour codes follow.
            guard code == extensionCode, start + 7 < bytes.count, bytes[start + 4] >> 4 == 2
            else { continue }
            guard bytes[start + 4] & 1 == 1 else { return nil }
            return .init(
                statedPrimaries: Int(bytes[start + 5]),
                transfer: Int(bytes[start + 6]),
                matrix: Int(bytes[start + 7])
            )
        }
        return nil
    }
}
