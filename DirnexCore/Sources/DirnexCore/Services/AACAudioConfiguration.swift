import Foundation

/// An AAC stream's `AudioSpecificConfig` (ISO/IEC 14496-3 §1.6.2.1), as far as Get Info needs it
/// (PLAN.md §M46 ▸ Slice 1): the object type, which names the profile, the rate and the channels.
///
/// Matroska keeps it as an AAC track's `CodecPrivate`, and an MP4 inside `esds`. An MP4's sample
/// description counts two channels for any AAC, so this is where its real count is.
public struct AACAudioConfiguration: Equatable, Sendable {
    /// The audio object type: 2 for LC, 5 for SBR, 29 for PS.
    public let objectType: Int
    /// The rate the core is coded at.
    public let sampleRate: Double?
    /// The rate after decoding: twice the core's for HE-AAC, where the configuration says so.
    public let outputSampleRate: Double?
    public let channels: Int?

    private static let rates: [Double] = [
        96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350
    ]

    /// `channelConfiguration` to a count: 7 is 7.1, and 11 to 14 are the 2013 amendment's layouts.
    private static let channelCounts: [Int: Int] = [
        1: 1, 2: 2, 3: 3, 4: 4, 5: 5, 6: 6, 7: 8, 11: 7, 12: 8, 13: 24, 14: 8
    ]

    /// `nil` for fewer bytes than the three fields take.
    public init?(_ data: Data) {
        var bits = BitCursor(bytes: [UInt8](data))
        guard var type = bits.read(5) else { return nil }
        if type == 31 {
            guard let extended = bits.read(6) else { return nil }
            type = 32 + extended
        }
        guard let rate = Self.readRate(&bits), let configuration = bits.read(4) else { return nil }
        sampleRate = rate
        // Parametric stereo codes one channel and plays two.
        let coded = Self.channelCounts[configuration]
        channels = type == 29 && coded == 1 ? 2 : coded
        // Explicit SBR or PS: the extension's rate, then the core's own object type, which is not the
        // profile a listener knows the stream by.
        if type == 5 || type == 29 {
            outputSampleRate = Self.readRate(&bits) ?? rate
        } else {
            outputSampleRate = rate
        }
        objectType = type
    }

    /// The profile's name, as AAC's own documents call it, or `nil` for a type with none here.
    public var profileName: String? {
        switch objectType {
        case 1: "Main"
        case 2: "LC"
        case 3: "SSR"
        case 4: "LTP"
        case 5: "HE-AAC"
        case 29: "HE-AAC v2"
        case 23: "LD"
        case 39: "ELD"
        case 42: "xHE-AAC"
        default: nil
        }
    }

    /// A sampling frequency index, or the frequency itself in 24 bits after index 15.
    private static func readRate(_ bits: inout BitCursor) -> Double? {
        guard let index = bits.read(4) else { return nil }
        if index == 15 { return bits.read(24).map(Double.init) }
        return rates.indices.contains(index) ? rates[index] : nil
    }
}

/// Reads bits most significant first.
private struct BitCursor {
    let bytes: [UInt8]
    var position = 0

    mutating func read(_ count: Int) -> Int? {
        guard position + count <= bytes.count * 8 else { return nil }
        var value = 0
        for _ in 0..<count {
            let bit = bytes[position / 8] >> (7 - position % 8) & 1
            value = value << 1 | Int(bit)
            position += 1
        }
        return value
    }
}
