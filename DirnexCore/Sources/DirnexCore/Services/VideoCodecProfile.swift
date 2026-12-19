import Foundation

/// A video codec's profile, level and bit depth, from the configuration record a container carries
/// beside it (PLAN.md §M46 ▸ Slice 1): H.264's `avcC`, HEVC's `hvcC` and AV1's `av1C`, which Matroska
/// keeps as `CodecPrivate` and an MP4 as a box of its sample description.
///
/// The names are the specifications' own and are not translated, as a codec's are not.
public struct VideoCodecProfile: Equatable, Sendable {
    public var profile: String?
    public var level: String?
    public var bitDepth: Int?
    /// The colour transfer the stream's own parameters give (ITU-T H.273), for HEVC alone, where a
    /// container often says nothing of it: 16 is PQ, 18 HLG.
    public var transfer: Int?

    public init(
        profile: String? = nil,
        level: String? = nil,
        bitDepth: Int? = nil,
        transfer: Int? = nil
    ) {
        self.profile = profile
        self.level = level
        self.bitDepth = bitDepth
        self.transfer = transfer
    }

    /// The profile a record names, by the codec it configures (`MediaCodecName`), or `nil` for a codec
    /// with no record read here or a record too short to say.
    public static func read(codec: String, configuration: Data?) -> VideoCodecProfile? {
        guard let configuration, !configuration.isEmpty else { return nil }
        let bytes = [UInt8](configuration)
        return switch codec {
        case "H.264": avc(bytes)
        case "HEVC": hevc(bytes)
        case "AV1": av1(bytes)
        case "MPEG-2": mpeg2(bytes)
        default: nil
        }
    }

    // MARK: - H.264

    /// ISO/IEC 14496-15 §5.3.3: the version, the profile, its compatibility flags and the level, then the
    /// parameter sets, and after them, for the High profiles alone, the chroma format and bit depths.
    static func avc(_ bytes: [UInt8]) -> VideoCodecProfile? {
        guard bytes.count >= 4, bytes[0] == 1 else { return nil }
        let profileIndication = Int(bytes[1])
        let constraints = bytes[2]
        var result = VideoCodecProfile(
            profile: avcProfileName(profileIndication, constraints: constraints),
            level: avcLevel(Int(bytes[3]), profile: profileIndication, constraints: constraints)
        )
        result.bitDepth = avcBitDepth(bytes, profile: profileIndication)
        return result
    }

    private static func avcProfileName(_ profile: Int, constraints: UInt8) -> String? {
        switch profile {
        // `constraint_set1_flag` on the Baseline profile is the Constrained Baseline profile.
        case 66: constraints & 0x40 != 0 ? "Constrained Baseline" : "Baseline"
        case 77: "Main"
        case 88: "Extended"
        case 100: "High"
        case 110: "High 10"
        case 122: "High 4:2:2"
        case 244: "High 4:4:4 Predictive"
        case 44: "CAVLC 4:4:4 Intra"
        case 118: "Multiview High"
        case 128: "Stereo High"
        default: nil
        }
    }

    /// `level_idc` is ten times the level, except level 1b: 9 in the High profiles, or 11 with
    /// `constraint_set3_flag` in Baseline, Main and Extended.
    private static func avcLevel(_ level: Int, profile: Int, constraints: UInt8) -> String? {
        guard level > 0 else { return nil }
        if level == 9 || (level == 11 && constraints & 0x10 != 0 && [66, 77, 88].contains(profile)) {
            return "1b"
        }
        return decimal(level / 10, level % 10)
    }

    /// The bit depth after the parameter sets, which only the High profiles write.
    private static func avcBitDepth(_ bytes: [UInt8], profile: Int) -> Int? {
        guard [100, 110, 122, 144, 244].contains(profile), bytes.count > 5 else { return nil }
        var index = 6
        let sequenceSets = Int(bytes[5] & 0x1F)
        guard skipParameterSets(sequenceSets, in: bytes, at: &index), index < bytes.count else {
            return nil
        }
        let pictureSets = Int(bytes[index])
        index += 1
        guard skipParameterSets(pictureSets, in: bytes, at: &index), index + 2 < bytes.count else {
            return nil
        }
        // `chroma_format` then `bit_depth_luma_minus8`, each under reserved bits set to one.
        guard bytes[index] & 0xFC == 0xFC, bytes[index + 1] & 0xF8 == 0xF8 else { return nil }
        return Int(bytes[index + 1] & 0x07) + 8
    }

    /// Steps over `count` parameter sets, each a 16-bit length and its bytes.
    private static func skipParameterSets(_ count: Int, in bytes: [UInt8], at index: inout Int) -> Bool {
        for _ in 0..<count {
            guard index + 1 < bytes.count else { return false }
            index += 2 + (Int(bytes[index]) << 8 | Int(bytes[index + 1]))
        }
        return index <= bytes.count
    }

    // MARK: - HEVC

    /// The sequence parameter set the record carries, and failing that the record's own head
    /// (ISO/IEC 14496-15 §8.3.3): the profile in byte 1's low five bits, the level in byte 12 at thirty
    /// times its value, the luma bit depth less eight in byte 17's low three. The parameter set comes
    /// first because some records' heads are wrong (`HEVCSequenceParameters`).
    static func hevc(_ bytes: [UInt8]) -> VideoCodecProfile? {
        guard bytes.count >= 23, bytes[0] == 1 else { return nil }
        let recordProfile = hevcProfileName(Int(bytes[1] & 0x1F))
        if let sequence = HEVCSequenceParameters(record: Data(bytes)) {
            return VideoCodecProfile(
                profile: hevcProfileName(sequence.profile) ?? recordProfile,
                level: hevcLevel(sequence.level),
                bitDepth: sequence.bitDepthLuma,
                // 2 is "unspecified".
                transfer: sequence.transfer == 2 ? nil : sequence.transfer
            )
        }
        return VideoCodecProfile(
            profile: recordProfile,
            level: hevcLevel(Int(bytes[12])),
            bitDepth: Int(bytes[17] & 0x07) + 8
        )
    }

    private static func hevcLevel(_ level: Int) -> String? {
        level > 0 ? decimal(level / 30, level % 30 / 3) : nil
    }

    private static func hevcProfileName(_ profile: Int) -> String? {
        switch profile {
        case 1: "Main"
        case 2: "Main 10"
        case 3: "Main Still Picture"
        case 4: "Range Extensions"
        case 5: "High Throughput"
        case 6: "Multiview Main"
        case 7: "Scalable Main"
        case 8: "3D Main"
        case 9: "Screen Content Coding"
        default: nil
        }
    }

    // MARK: - AV1

    /// The AV1 codec ISO media file format binding §2.3: a marker and version byte, then the profile in
    /// three bits and the level's index in five, then the tier and the two bit-depth flags.
    static func av1(_ bytes: [UInt8]) -> VideoCodecProfile? {
        guard bytes.count >= 4, bytes[0] == 0x81 else { return nil }
        let profile = Int(bytes[1] >> 5)
        let levelIndex = Int(bytes[1] & 0x1F)
        let highBitDepth = bytes[2] & 0x40 != 0
        let twelveBit = bytes[2] & 0x20 != 0
        let names = ["Main", "High", "Professional"]
        return VideoCodecProfile(
            profile: names.indices.contains(profile) ? names[profile] : nil,
            // AV1 writes its levels with their fraction, "4.0". Index 31 means no level restriction,
            // which names no level.
            level: levelIndex < 24 ? "\(2 + (levelIndex >> 2)).\(levelIndex & 3)" : nil,
            bitDepth: highBitDepth ? (twelveBit && profile == 2 ? 12 : 10) : 8
        )
    }

    // MARK: - MPEG-2

    /// The sequence extension after the sequence header (ISO/IEC 13818-2 §6.2.2.3): its start code,
    /// then four bits naming it, then the profile in three bits and the level in four, under an escape
    /// bit that marks the 4:2:2 and multiview profiles. Every MPEG-2 picture is eight bits.
    static func mpeg2(_ bytes: [UInt8]) -> VideoCodecProfile? {
        var index = 0
        while index + 5 < bytes.count {
            defer { index += 1 }
            guard bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1, bytes[index + 3] == 0xB5,
                  bytes[index + 4] >> 4 == 1
            else { continue }
            let indication = Int(bytes[index + 4] & 0x0F) << 4 | Int(bytes[index + 5] >> 4)
            if indication & 0x80 != 0 {
                let level: String? = switch indication {
                case 0x82: "High"
                case 0x85: "Main"
                default: nil
                }
                return VideoCodecProfile(
                    profile: level == nil ? nil : "4:2:2",
                    level: level,
                    bitDepth: 8
                )
            }
            let profiles = [
                1: "High",
                2: "Spatially Scalable",
                3: "SNR Scalable",
                4: "Main",
                5: "Simple"
            ]
            let levels = [4: "High", 6: "High 1440", 8: "Main", 10: "Low"]
            return VideoCodecProfile(
                profile: profiles[indication >> 4 & 0x07],
                level: levels[indication & 0x0F],
                bitDepth: 8
            )
        }
        return nil
    }

    /// "4.1", or "4" with no fraction.
    private static func decimal(_ whole: Int, _ tenth: Int) -> String {
        tenth == 0 ? "\(whole)" : "\(whole).\(tenth)"
    }
}
