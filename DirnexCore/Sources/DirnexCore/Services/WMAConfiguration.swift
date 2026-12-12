import Foundation

/// Everything a WMA stream's format decides before its first packet (docs/WINDOWS-MEDIA.md ▸ WMA ▸
/// The format, and ▸ Frames and blocks): the version and flags, the frame and block lengths, noise
/// coding, the exponent bands and high bands of each block length, and which coefficient codes serve.
public struct WMAConfiguration: Equatable, Sendable {
    public let version: Int
    public let channels: Int
    public let sampleRate: Int
    public let bitRate: Int
    /// The bytes a packet holds: a superframe with the reservoir, a frame without.
    public let blockAlign: Int
    public let usesHuffmanExponents: Bool
    public let usesReservoir: Bool
    public let usesVariableBlocks: Bool
    /// A frame is `1 << frameBits` samples a channel.
    public let frameBits: Int
    public let blockLengthCount: Int
    public let usesNoiseCoding: Bool
    let byteOffsetBits: Int
    /// The first coefficient coded: 3 for version 1, 0 for version 2.
    let firstCoefficient: Int
    /// Indexed by block length number: one past the last coded coefficient, where the high band starts,
    /// and the high bands' widths.
    let lastCoefficient: [Int]
    let highBandStart: [Int]
    let highBands: [[Int]]
    /// The exponent band widths, five rows of 25 laid out as FFmpeg keeps them, since a fill can read
    /// past one row into the next (▸ Exponents).
    let exponentBands: [Int]
    let noiseScale: Float
    /// The coefficient code pair: codes `2 × pair` and `2 × pair + 1`.
    let codePair: Int

    public var frameLength: Int { 1 << frameBits }

    /// The configuration of a stream whose `WAVEFORMATEX` is `audio`, with `extraData` the bytes after
    /// its 18.
    public init(audio: AVIStream.Audio, extraData: Data) throws {
        let extra = [UInt8](extraData)
        switch audio.formatTag {
        case 0x0160: version = 1
        case 0x0161: version = 2
        default: throw WMAError.unsupported(String(format: "format tag 0x%04X", audio.formatTag))
        }
        var flags = 0
        let flagsAt = version == 1 ? 2 : 4
        if extra.count >= flagsAt + 2 { flags = Int(extra[flagsAt]) | Int(extra[flagsAt + 1]) << 8 }
        channels = audio.channels
        sampleRate = audio.sampleRate
        bitRate = audio.averageBytesPerSecond * 8
        blockAlign = audio.blockAlign
        guard (1...2).contains(channels), (1...50000).contains(sampleRate), bitRate > 0, blockAlign > 0 else {
            throw WMAError.unsupported("\(channels) channels at \(sampleRate) Hz, \(bitRate) bit/s")
        }
        usesHuffmanExponents = flags & 1 != 0
        usesReservoir = flags & 2 != 0
        // FFmpeg turns blocks of several lengths off for one file it was sent (▸ The format).
        usesVariableBlocks = flags & 4 != 0 && !(version == 2 && extra.count >= 8 && flags == 0x000D)

        frameBits = sampleRate <= 16000 ? 9 : sampleRate <= 22050 || version == 1 && sampleRate <= 32000 ? 10 : 11
        let frameLength = 1 << frameBits
        if usesVariableBlocks {
            var count = (flags >> 3 & 3) + 1
            if bitRate / channels >= 32000 { count += 2 }
            blockLengthCount = min(count, frameBits - 7) + 1
        } else {
            blockLengthCount = 1
        }

        let rate = audio.sampleRate
        var rounded = rate
        if version == 2 { rounded = [44100, 22050, 16000, 11025, 8000].first { rate >= $0 } ?? rate }
        let perSample = Float(bitRate) / Float(channels * sampleRate)
        let figure = channels == 2 ? Float(Double(perSample) * 1.6) : perSample
        byteOffsetBits = Self.floorLog2(Int(Double(perSample * Float(frameLength)) / 8 + 0.5)) + 2
        guard byteOffsetBits + 3 <= 25 else {
            throw WMAError.unsupported("a reservoir offset too wide")
        }
        let (noise, highFrequency) = Self.noiseCoding(
            rounded: rounded,
            rate: sampleRate,
            perSample: Double(perSample),
            figure: Double(figure)
        )
        usesNoiseCoding = noise
        firstCoefficient = version == 1 ? 3 : 0

        var bands = [Int](repeating: 0, count: 5 * 25)
        var counts = [Int](repeating: 0, count: 5)
        var last: [Int] = [], start: [Int] = [], high: [[Int]] = []
        for number in 0..<blockLengthCount {
            let length = frameLength >> number
            let row = version == 1 ? 0 : number
            let widths = version == 1
                ? Self.versionOneBands(length: length, rate: sampleRate)
                : Self.versionTwoBands(
                    length: length,
                    number: number,
                    frameBits: frameBits,
                    rate: sampleRate
                )
            for (index, width) in widths.enumerated() { bands[row * 25 + index] = width }
            counts[row] = widths.count
            last.append((frameLength - frameLength * 9 / 100) >> number)
            start.append(Int(Double(Float(length * 2) * highFrequency / Float(sampleRate)) + 0.5))
            // From the row as it stands now (▸ Frames and blocks, version 1's bands).
            high.append(try Self.highBands(
                Array(bands[number * 25..<number * 25 + counts[number]]),
                start: start[number],
                end: last[number]
            ))
        }
        exponentBands = bands
        lastCoefficient = last
        highBandStart = start
        highBands = high
        noiseScale = usesHuffmanExponents ? 0.02 : 0.04
        codePair = sampleRate >= 32000 && Double(figure) < 0.72 ? 0
            : sampleRate >= 32000 && Double(figure) < 1.16 ? 1 : 2
    }

    /// The parts of `widths` between `start` and `end`: the high bands, of which there are at most 16.
    private static func highBands(_ widths: [Int], start: Int, end: Int) throws -> [Int] {
        var position = 0
        var high: [Int] = []
        for width in widths {
            let bandStart = max(position, start)
            position += width
            let bandEnd = min(position, end)
            if bandEnd > bandStart { high.append(bandEnd - bandStart) }
        }
        guard high.count <= 16 else { throw WMAError.unsupported("more than 16 high bands") }
        return high
    }

    /// The largest `n` with 2^n at or under `value`, and 0 for anything under 2.
    static func floorLog2(_ value: Int) -> Int {
        value < 2 ? 0 : Int.bitWidth - 1 - value.leadingZeroBitCount
    }

    /// Whether noise coding is on, and where the coded spectrum stops (▸ Frames and blocks, the table).
    private static func noiseCoding(
        rounded: Int,
        rate: Int,
        perSample: Double,
        figure: Double
    ) -> (Bool, Float) {
        // Single precision, each multiplication done in double, as FFmpeg keeps it.
        var high = Float(Double(rate) * 0.5)
        func scale(_ factor: Double) { high = Float(Double(high) * factor) }
        switch rounded {
        case 44100:
            if figure >= 0.61 { return (false, high) }
            scale(0.4)
        case 22050:
            if figure >= 1.16 { return (false, high) }
            scale(figure >= 0.72 ? 0.7 : 0.6)
        case 16000:
            scale(perSample > 0.5 ? 0.5 : 0.3)
        case 11025:
            scale(0.7)
        case 8000:
            if perSample > 0.75 { return (false, high) }
            scale(perSample <= 0.625 ? 0.5 : 0.65)
        default:
            scale(perSample >= 0.8 ? 0.75 : perSample >= 0.6 ? 0.6 : 0.5)
        }
        return (true, high)
    }

    /// Version 1's bands for a block of `length`: every difference between the critical frequencies'
    /// positions, 0 included, up to the band that reaches the end.
    private static func versionOneBands(length: Int, rate: Int) -> [Int] {
        var widths: [Int] = []
        var previous = 0
        for frequency in WMATables.criticalFrequencies {
            let position = min(length, (length * 2 * frequency + rate / 2) / rate)
            widths.append(position - previous)
            if position >= length { break }
            previous = position
        }
        return widths
    }

    /// Version 2's bands: from a table for the shorter blocks of the higher rates, otherwise from the
    /// critical frequencies' positions in fours.
    private static func versionTwoBands(length: Int, number: Int, frameBits: Int, rate: Int) -> [Int] {
        let row = frameBits - 7 - number
        if row < 3 {
            let table = rate >= 44100 ? WMATables.exponentBands44100
                : rate >= 32000 ? WMATables.exponentBands32000
                : rate >= 22050 ? WMATables.exponentBands22050 : nil
            if let table { return table[row].map(Int.init) }
        }
        var widths: [Int] = []
        var previous = 0
        for frequency in WMATables.criticalFrequencies {
            let position = min(length, (length * 2 * frequency + rate * 2) / (4 * rate) * 4)
            if position > previous { widths.append(position - previous) }
            if position >= length { break }
            previous = position
        }
        return widths
    }

    /// The bands of block length number `number`, as the fill reads them: from that row on, running
    /// into the rows after it.
    func bandRow(_ number: Int) -> ArraySlice<Int> {
        exponentBands[(number * 25)...]
    }
}

extension WMAConfiguration {
    /// The configuration of an ASF stream, when it is WMA version 1 or 2.
    public init(stream: ASFStream) throws {
        guard let audio = stream.audio else { throw WMAError.unsupported("not a sound") }
        try self.init(audio: audio, extraData: stream.extraData)
    }
}
