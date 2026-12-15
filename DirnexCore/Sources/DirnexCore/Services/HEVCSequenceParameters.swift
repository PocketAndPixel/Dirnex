import Foundation

/// What an HEVC sequence parameter set says of the picture (ITU-T H.265 §7.3.2.2.1), read as far as
/// the colour description in its usability information (§E.2.1), for Get Info (PLAN.md §M46 ▸ Slice 1).
///
/// **The parameter set, not the record around it.** Measured 2026-12-15 over the NAS share's UHD films:
/// the `hvcC` records of two x265 WEB-DL releases claim level 1 or 2, 8 bits and monochrome, where the
/// sequence parameter set they carry says level 5, 10 bits and 4:2:0, as FFmpeg reads it. And the
/// transfer that marks a picture as HDR is in the parameter set alone: 40 of the share's PQ films have
/// no Matroska `Colour` element at all.
public struct HEVCSequenceParameters: Equatable, Sendable {
    public var profile = 0
    public var isHighTier = false
    /// Thirty times the level.
    public var level = 0
    public var chromaFormat = 1
    public var bitDepthLuma = 8
    public var width = 0
    public var height = 0
    /// The colour description's code points (ITU-T H.273), where the usability information gives one.
    public var primaries: Int?
    public var transfer: Int?
    public var matrix: Int?

    public init() {}

    /// The first sequence parameter set in `record`, an `hvcC`, or `nil` for a record without one or a
    /// set this cannot read.
    public init?(record: Data) {
        guard let unit = Self.units(in: record).first(where: { Self.type($0) == 33 }) else { return nil }
        self.init(unit: unit)
    }

    /// The parameters in `unit`, a type 33 unit with its two-byte header.
    public init?(unit: Data) {
        guard Self.type(unit) == 33, unit.count > 2 else { return nil }
        // The payload starts after the second header byte; `payload` drops the first.
        var bits = ForwardBitReader(H264NALUnits.payload(Data(unit.dropFirst()), limit: 4096))
        _ = bits.read(4)
        let subLayers = bits.read(3)
        _ = bits.read(1)
        readProfileTierLevel(&bits, subLayers: subLayers)
        _ = bits.readUnsignedGolomb()
        chromaFormat = bits.readUnsignedGolomb()
        if chromaFormat == 3 { _ = bits.read(1) }
        width = bits.readUnsignedGolomb()
        height = bits.readUnsignedGolomb()
        if bits.read(1) == 1 {
            for _ in 0..<4 {
                _ = bits.readUnsignedGolomb()
            }
        }
        bitDepthLuma = bits.readUnsignedGolomb() + 8
        _ = bits.readUnsignedGolomb()
        let pictureOrderBits = bits.readUnsignedGolomb() + 4
        guard !bits.isExhausted, chromaFormat <= 3, bitDepthLuma <= 16, pictureOrderBits <= 16 else {
            return nil
        }
        guard Self.skipToUsability(&bits, subLayers: subLayers, pictureOrderBits: pictureOrderBits),
              !bits.isExhausted
        else { return }
        readColourDescription(&bits)
    }

    /// §7.3.3: the general profile, tier and level, then each sub-layer's, which are passed over.
    private mutating func readProfileTierLevel(_ bits: inout ForwardBitReader, subLayers: Int) {
        _ = bits.read(2)
        isHighTier = bits.read(1) == 1
        profile = bits.read(5)
        _ = bits.read(32)
        _ = bits.read(48)
        level = bits.read(8)
        var profilePresent: [Bool] = []
        var levelPresent: [Bool] = []
        for _ in 0..<subLayers {
            profilePresent.append(bits.read(1) == 1)
            levelPresent.append(bits.read(1) == 1)
        }
        if subLayers > 0 { _ = bits.read(2 * (8 - subLayers)) }
        for layer in 0..<subLayers {
            if profilePresent[layer] { _ = bits.read(88) }
            if levelPresent[layer] { _ = bits.read(8) }
        }
    }

    /// Steps from the sub-layer ordering to `vui_parameters_present_flag`, answering whether the set
    /// has usability information.
    private static func skipToUsability(
        _ bits: inout ForwardBitReader,
        subLayers: Int,
        pictureOrderBits: Int
    ) -> Bool {
        let orderingForEach = bits.read(1) == 1
        for _ in (orderingForEach ? 0 : subLayers)...subLayers {
            for _ in 0..<3 {
                _ = bits.readUnsignedGolomb()
            }
        }
        for _ in 0..<6 {
            _ = bits.readUnsignedGolomb()
        }
        if bits.read(1) == 1, bits.read(1) == 1 { skipScalingLists(&bits) }
        _ = bits.read(2)
        if bits.read(1) == 1 {
            _ = bits.read(8)
            _ = bits.readUnsignedGolomb()
            _ = bits.readUnsignedGolomb()
            _ = bits.read(1)
        }
        let setCount = bits.readUnsignedGolomb()
        guard setCount <= 64, !bits.isExhausted else { return false }
        var sets = ShortTermReferenceSets()
        for index in 0..<setCount {
            guard sets.read(index, from: &bits) else { return false }
        }
        if bits.read(1) == 1 {
            let longTermCount = bits.readUnsignedGolomb()
            guard longTermCount <= 32 else { return false }
            for _ in 0..<longTermCount {
                _ = bits.read(pictureOrderBits + 1)
            }
        }
        _ = bits.read(2)
        return bits.read(1) == 1
    }

    /// §7.3.4: each matrix copied from another or listed coefficient by coefficient.
    private static func skipScalingLists(_ bits: inout ForwardBitReader) {
        for size in 0..<4 {
            for _ in stride(from: 0, to: 6, by: size == 3 ? 3 : 1) {
                if bits.read(1) == 0 {
                    _ = bits.readUnsignedGolomb()
                    continue
                }
                if size > 1 { _ = bits.readSignedGolomb() }
                for _ in 0..<min(64, 1 << (4 + (size << 1))) {
                    _ = bits.readSignedGolomb()
                }
            }
        }
    }

    /// §E.2.1, as far as the colour description.
    private mutating func readColourDescription(_ bits: inout ForwardBitReader) {
        if bits.read(1) == 1, bits.read(8) == 255 { _ = bits.read(32) }
        if bits.read(1) == 1 { _ = bits.read(1) }
        guard bits.read(1) == 1 else { return }
        _ = bits.read(4)
        guard bits.read(1) == 1 else { return }
        let codes = (bits.read(8), bits.read(8), bits.read(8))
        guard !bits.isExhausted else { return }
        (primaries, transfer, matrix) = codes
    }

    // MARK: - Units

    /// A unit's type, from the first of its two header bytes: 32 VPS, 33 SPS, 34 PPS.
    static func type(_ unit: Data) -> Int {
        unit.first.map { Int($0 >> 1 & 0x3F) } ?? -1
    }

    /// The units an `hvcC` record's arrays hold (ISO/IEC 14496-15 §8.3.3.1), after its 22-byte head.
    static func units(in record: Data) -> [Data] {
        let bytes = [UInt8](record)
        guard bytes.count > 22 else { return [] }
        var units: [Data] = []
        var index = 23
        for _ in 0..<Int(bytes[22]) {
            guard index + 3 <= bytes.count else { break }
            let count = Int(bytes[index + 1]) << 8 | Int(bytes[index + 2])
            index += 3
            for _ in 0..<count {
                guard index + 2 <= bytes.count else { return units }
                let length = Int(bytes[index]) << 8 | Int(bytes[index + 1])
                guard index + 2 + length <= bytes.count else { return units }
                units.append(Data(bytes[(index + 2)..<(index + 2 + length)]))
                index += 2 + length
            }
        }
        return units
    }
}

/// The short-term reference picture sets of a sequence (§7.3.7), kept as their picture-order deltas,
/// since a set predicted from the one before has as many entries as that one's deltas say (§7.4.8).
private struct ShortTermReferenceSets {
    private var negative: [[Int]] = []
    private var positive: [[Int]] = []

    /// Reads set `index`, `false` when it makes no sense.
    mutating func read(_ index: Int, from bits: inout ForwardBitReader) -> Bool {
        if index > 0, bits.read(1) == 1 { return readPredicted(from: &bits) }
        let negativeCount = bits.readUnsignedGolomb()
        let positiveCount = bits.readUnsignedGolomb()
        guard negativeCount <= 16, positiveCount <= 16 else { return false }
        var poc = 0
        var below: [Int] = []
        for _ in 0..<negativeCount {
            poc -= bits.readUnsignedGolomb() + 1
            _ = bits.read(1)
            below.append(poc)
        }
        poc = 0
        var above: [Int] = []
        for _ in 0..<positiveCount {
            poc += bits.readUnsignedGolomb() + 1
            _ = bits.read(1)
            above.append(poc)
        }
        negative.append(below)
        positive.append(above)
        return !bits.isExhausted
    }

    /// A set predicted from the one before it, as equations 7-61 and 7-62 derive it.
    private mutating func readPredicted(from bits: inout ForwardBitReader) -> Bool {
        guard let referenceBelow = negative.last, let referenceAbove = positive.last else { return false }
        let sign = bits.read(1)
        let deltaRPS = (1 - 2 * sign) * (bits.readUnsignedGolomb() + 1)
        let count = referenceBelow.count + referenceAbove.count
        var useDelta: [Bool] = []
        for _ in 0...count {
            let used = bits.read(1) == 1
            useDelta.append(used || bits.read(1) == 1)
        }
        var below: [Int] = []
        for (place, delta) in referenceAbove.enumerated().reversed() {
            let poc = delta + deltaRPS
            if poc < 0, useDelta[referenceBelow.count + place] { below.append(poc) }
        }
        if deltaRPS < 0, useDelta[count] { below.append(deltaRPS) }
        for (place, delta) in referenceBelow.enumerated() {
            let poc = delta + deltaRPS
            if poc < 0, useDelta[place] { below.append(poc) }
        }
        var above: [Int] = []
        for (place, delta) in referenceBelow.enumerated().reversed() {
            let poc = delta + deltaRPS
            if poc > 0, useDelta[place] { above.append(poc) }
        }
        if deltaRPS > 0, useDelta[count] { above.append(deltaRPS) }
        for (place, delta) in referenceAbove.enumerated() {
            let poc = delta + deltaRPS
            if poc > 0, useDelta[referenceBelow.count + place] { above.append(poc) }
        }
        negative.append(below)
        positive.append(above)
        return !bits.isExhausted && below.count <= 16 && above.count <= 16
    }
}
