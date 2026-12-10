// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ The sequence); nothing here is FFmpeg's.

/// A simple- or main-profile stream's sequence header, STRUCT_C (ST 421 Annex J, Table 263): the
/// 32 bits a container carries before the pictures. The picture's size comes from the container.
public struct VC1Sequence: Sendable, Equatable {
    public enum Profile: Sendable, Equatable {
        case simple
        case main
    }

    /// How PQINDEX gives the picture quantizer and its kind (Table 259).
    public enum Quantizer: Sendable, Equatable {
        /// From PQINDEX alone (Table 36).
        case implicit
        /// PQINDEX, with a bit in each picture saying which kind.
        case explicit
        case nonUniform
        case uniform
    }

    public let width: Int
    public let height: Int
    public let profile: Profile
    public let loopFilter: Bool
    public let multiresolution: Bool
    public let fastChromaMotion: Bool
    public let extendedMotionVectors: Bool
    /// DQUANT: 0, or 1 or 2 when the quantizer may change within a picture.
    public let macroblockQuantizer: Int
    public let variableTransform: Bool
    public let overlap: Bool
    public let syncMarkers: Bool
    public let rangeReduction: Bool
    public let maximumBFrames: Int
    public let quantizer: Quantizer
    public let frameInterpolation: Bool

    /// The header in the first four bytes of `configuration`, for a picture `width` × `height`, or
    /// nil for another profile, a reserved bit with the wrong value, or a size outside 2 to 8192.
    /// Bytes after the four are not read, as FFmpeg does not read them.
    public init?(width: Int, height: Int, configuration: [UInt8]) {
        guard configuration.count >= 4, (2...8192).contains(width), (2...8192).contains(height)
        else { return nil }
        let bits = UInt32(configuration[0]) << 24 | UInt32(configuration[1]) << 16
            | UInt32(configuration[2]) << 8 | UInt32(configuration[3])
        func field(_ start: Int, _ count: Int) -> Int {
            Int(bits >> UInt32(32 - start - count)) & (1 << count - 1)
        }
        // PROFILE is four bits, 0 or 4: the two after the profile's own are zero.
        switch field(0, 4) {
        case 0: profile = .simple
        case 4: profile = .main
        default: return nil
        }
        // Reserved3 is 0, Reserved4 1, Reserved5 0 and Reserved6 1.
        guard field(13, 1) == 0, field(15, 1) == 1, field(21, 1) == 0, field(31, 1) == 1 else { return nil }
        self.width = width
        self.height = height
        loopFilter = field(12, 1) == 1
        multiresolution = field(14, 1) == 1
        fastChromaMotion = field(16, 1) == 1
        extendedMotionVectors = field(17, 1) == 1
        macroblockQuantizer = field(18, 2)
        variableTransform = field(20, 1) == 1
        overlap = field(22, 1) == 1
        syncMarkers = field(23, 1) == 1
        rangeReduction = field(24, 1) == 1
        maximumBFrames = field(25, 3)
        quantizer = [.implicit, .explicit, .nonUniform, .uniform][field(28, 2)]
        frameInterpolation = field(30, 1) == 1
        guard macroblockQuantizer < 3 else { return nil }
        // The simple profile always rounds chroma vectors and never extends them (§J.1.11, J.1.12).
        if profile == .simple, !fastChromaMotion || extendedMotionVectors { return nil }
    }

    /// The first tool in the stream this decoder does not decode, named, or nil when it decodes them
    /// all (PLAN.md §M44 ▸ Slice 5). Multiresolution and sync markers keep the card, since FFmpeg
    /// uses neither, so nothing here could check them.
    public var unsupportedTool: String? {
        if multiresolution { return "multiresolution" }
        if syncMarkers { return "sync markers" }
        return nil
    }

    var macroblockColumns: Int {
        (width + 15) / 16
    }

    var macroblockRows: Int {
        (height + 15) / 16
    }

    /// Whether `picture`, a frame of this sequence, is a B- or BI-picture: one shown before the anchor
    /// decoded ahead of it. Read from PTYPE alone (Table 33), so a reserved BFRACTION still marks one.
    /// A frame of one byte or none is a skipped P-picture (§7.1.1.4).
    public func isBidirectional(_ picture: some Collection<UInt8>) -> Bool {
        guard maximumBFrames > 0 else { return false }
        var bytes = picture.makeIterator()
        guard let first = bytes.next(), let second = bytes.next() else { return false }
        // INTERPFRM, FRMCNT and RANGEREDFRM come first; then PTYPE is 1 for a P-picture, 01 for an
        // I-picture and 00 for a B- or BI-picture.
        let start = (frameInterpolation ? 1 : 0) + 2 + (rangeReduction ? 1 : 0)
        return (Int(first) << 8 | Int(second)) >> (14 - start) & 3 == 0
    }
}
