import Foundation
import Testing

@testable import DirnexCore

/// The WMA fixtures (PLAN.md §M44 ▸ Slice 2), written by `scripts/generate_wma_fixtures.py`: FFmpeg's
/// encoder over tones with a little noise, each file beside FFmpeg's own decode of it as raw DEFLATE
/// of interleaved single precision samples.
enum WMAFixtures {
    static func data(_ name: String, _ kind: String) throws -> Data {
        guard let url = Bundle.module.url(
            forResource: name,
            withExtension: kind,
            subdirectory: "Fixtures/WMA"
        )
        else { throw CocoaError(.fileNoSuchFile) }
        return try Data(contentsOf: url)
    }

    /// FFmpeg's samples for `name`.
    static func reference(_ name: String) throws -> [Float] {
        let raw = try (data(name, "f32.deflate") as NSData).decompressed(using: .zlib) as Data
        return raw.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// A fixture opened: the file, its sound stream and the stream's configuration.
    struct Opened {
        let file: ASFFile
        let stream: ASFStream
        let configuration: WMAConfiguration
    }

    static func open(_ name: String) throws -> Opened {
        let file = try ASFFile(source: DataByteSource(data(name, "wma")))
        let stream = try #require(file.streams.first { $0.audio != nil })
        return Opened(
            file: file,
            stream: stream,
            configuration: try WMAConfiguration(stream: stream)
        )
    }

    /// Every object of `name` through one decoder, given as FFmpeg gives it: the first two frames
    /// dropped and the frame left at the end added (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Output).
    static func decode(_ name: String) throws -> (samples: [Float], failures: Int) {
        let opened = try open(name)
        let (file, stream, configuration) = (opened.file, opened.stream, opened.configuration)
        var decoder = WMADecoder(configuration)
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var samples: [Float] = []
        var failures = 0
        while let object = try demuxer.next(track: UInt64(stream.number)) {
            let decoded = decoder.decode(object.data)
            samples += decoded.samples
            failures += decoded.failures
        }
        samples.removeFirst(
            min(samples.count, 2 * configuration.frameLength * configuration.channels)
        )
        samples += decoder.remainder()
        return (samples, failures)
    }

    /// Each channel's signal to difference ratio in dB, with `reference` the signal.
    static func ratios(_ samples: [Float], _ reference: [Float], channels: Int) -> [Double] {
        (0..<channels).map { channel in
            var signal = 0.0, difference = 0.0
            for index in stride(from: channel, to: min(samples.count, reference.count), by: channels) {
                let value = Double(reference[index])
                signal += value * value
                difference += (value - Double(samples[index])) * (value - Double(samples[index]))
            }
            return difference == 0 ? .infinity : 10 * log10(signal / difference)
        }
    }
}

@Suite("WMA decoder against FFmpeg")
struct WMADecoderTests {
    @Test(
        "every fixture decodes to FFmpeg's samples",
        arguments: [
            "lavc-wmav2-44k-32k", "lavc-wmav2-48k-64k", "lavc-wmav2-22k-40k", "lavc-wmav2-16k-24k",
            "lavc-wmav1-22k-24k", "lavc-wmav1-32k-48k", "lavc-wmav1-44k-64k",
            "minted-wmav2-lsp-44k", "minted-wmav2-huffman-22k", "minted-wmav1-lsp-32k"
        ]
    )
    func matchesFFmpeg(name: String) throws {
        let configuration = try WMAFixtures.open(name).configuration
        let (samples, failures) = try WMAFixtures.decode(name)
        let reference = try WMAFixtures.reference(name)
        #expect(failures == 0)
        #expect(samples.count == reference.count)
        let ratios = WMAFixtures.ratios(samples, reference, channels: configuration.channels)
        #expect(ratios.allSatisfy { $0 > 130 }, "\(ratios)")
    }
}

@Suite("WMA configuration")
struct WMAConfigurationTests {
    static func audio(
        tag: UInt16 = 0x0161,
        channels: Int = 2,
        rate: Int = 44100,
        bitRate: Int = 128_000
    ) -> AVIStream.Audio {
        var audio = AVIStream.Audio()
        audio.formatTag = tag
        audio.channels = channels
        audio.sampleRate = rate
        audio.averageBytesPerSecond = bitRate / 8
        audio.blockAlign = 5945
        audio.bitsPerSample = 16
        return audio
    }

    /// Version 2's flags, at the fifth byte of the ten its format carries.
    static func extra(_ flags: UInt16, count: Int = 10) -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        bytes[4] = UInt8(flags & 0xFF)
        bytes[5] = UInt8(flags >> 8)
        return Data(bytes)
    }

    @Test("the WMV sample's sound, from its captured header: the reservoir and five block lengths")
    func sample() throws {
        let file = try ASFFile(
            source: SparseCaptureSource(fixture: "sample-1440p.wmv", folder: "ASF")
        )
        let stream = try #require(file.streams.first { $0.isSound })
        let configuration = try WMAConfiguration(stream: stream)
        #expect(
            configuration.version == 2 && configuration.channels == 2 && configuration.sampleRate == 44100
        )
        #expect(
            configuration.usesHuffmanExponents && configuration.usesReservoir && configuration.usesVariableBlocks
        )
        #expect(configuration.frameBits == 11 && configuration.blockLengthCount == 5)
        #expect(!configuration.usesNoiseCoding && configuration.codePair == 2)
        #expect(configuration.byteOffsetBits == 10 && configuration.blockAlign == 5945)
        #expect(configuration.lastCoefficient == [1864, 932, 466, 233, 116])
        // Lengths 512, 256 and 128 take their bands from the 44 100 table; 2 048 and 1 024 work theirs out.
        #expect(
            Array(configuration.bandRow(2).prefix(17)) == WMATables.exponentBands44100[2].map(
                Int.init
            )
        )
        #expect(
            Array(configuration.bandRow(4).prefix(12)) == WMATables.exponentBands44100[0].map(
                Int.init
            )
        )
        for number in 0..<5 {
            #expect(configuration.bandRow(number).prefix(25).reduce(0, +) == 2048 >> number)
        }
    }

    @Test(
        "flags 0x000D in ten bytes of version 2 turn blocks of several lengths off, as FFmpeg does"
    )
    func variableBlocksQuirk() throws {
        #expect(
            try !WMAConfiguration(audio: Self.audio(), extraData: Self.extra(0x000D)).usesVariableBlocks
        )
        #expect(
            try WMAConfiguration(audio: Self.audio(), extraData: Self.extra(0x000D, count: 6)).usesVariableBlocks
        )
        #expect(
            try WMAConfiguration(audio: Self.audio(), extraData: Self.extra(0x000F)).usesVariableBlocks
        )
    }

    @Test("noise coding, the high frequency and the code pair follow the rate and bits a sample")
    func rateRules() throws {
        // 44.1 kHz stereo at 32 kb/s: 0.58 bits a sample by 1.6, under 0.61, so noise from 40 % of the band.
        let low = try WMAConfiguration(
            audio: Self.audio(bitRate: 32000),
            extraData: Self.extra(0x0001)
        )
        #expect(low.usesNoiseCoding && low.codePair == 0)
        #expect(low.highBandStart == [Int((Float(4096) * 8820 / 44100) + 0.5)])
        #expect(low.highBands[0].reduce(0, +) == low.lastCoefficient[0] - low.highBandStart[0])
        let high = try WMAConfiguration(
            audio: Self.audio(bitRate: 64000),
            extraData: Self.extra(0x0001)
        )
        #expect(!high.usesNoiseCoding && high.codePair == 2)
        // Version 1 rounds no rate, and starts its coefficients at 3.
        var version1 = Self.audio(tag: 0x0160, rate: 32000, bitRate: 48000)
        version1.blockAlign = 1000
        let first = try WMAConfiguration(audio: version1, extraData: Data([0, 0, 1, 0]))
        #expect(
            first.version == 1 && first.frameBits == 10 && first.firstCoefficient == 3 && first.usesNoiseCoding
        )
    }

    @Test("WMA Pro, more than two channels and rates above 50 kHz are refused")
    func refusals() {
        #expect(throws: WMAError.self) { try WMAConfiguration(
            audio: Self.audio(tag: 0x0162),
            extraData: Self.extra(1)
        ) }
        #expect(throws: WMAError.self) { try WMAConfiguration(
            audio: Self.audio(channels: 6),
            extraData: Self.extra(1)
        ) }
        #expect(throws: WMAError.self) { try WMAConfiguration(
            audio: Self.audio(rate: 96000),
            extraData: Self.extra(1)
        ) }
    }

    @Test("an object's frames, from its superframe headers")
    func frameCount() throws {
        let configuration = try WMAConfiguration(audio: Self.audio(), extraData: Self.extra(0x000F))
        var object = Data(count: 3 * 5945)
        object[0] = 0x37
        object[5945] = 0x48
        object[2 * 5945] = 0x09
        #expect(configuration.frameCount(of: object) == 7 + 8 + 9)
        let fixed = try WMAConfiguration(audio: Self.audio(), extraData: Self.extra(0x0001))
        #expect(fixed.frameCount(of: object) == 3)
    }
}

@Suite("WMA codes")
struct WMACodeTests {
    /// `entries` written one after another, each `(code, length)`, and read back with `code`.
    static func roundTrip(_ code: WMACode, _ entries: [(code: Int, length: Int)]) -> [Int] {
        var bits: [Bool] = []
        for entry in entries {
            for shift in (0..<entry.length).reversed() { bits.append(entry.code >> shift & 1 == 1) }
        }
        var bytes = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { bytes[index / 8] |= 0x80 >> (index % 8) }
        var reader = WMABitReader(bytes)
        return entries.map { _ in code.read(&reader) }
    }

    @Test("every symbol of every code reads back from its own bits")
    func everySymbol() {
        let packed: [(WMACode, [UInt32])] = [
            (WMACode.scale, WMATables.scaleCode),
            (WMACode.coefficients[0], WMATables.coefficientCode0),
            (WMACode.coefficients[1], WMATables.coefficientCode1),
            (WMACode.coefficients[2], WMATables.coefficientCode2),
            (WMACode.coefficients[3], WMATables.coefficientCode3),
            (WMACode.coefficients[4], WMATables.coefficientCode4),
            (WMACode.coefficients[5], WMATables.coefficientCode5)
        ]
        for (code, table) in packed {
            let entries = table.map { (Int($0 & 0xFFFFFF), Int($0 >> 24)) }
            #expect(Self.roundTrip(code, entries) == Array(table.indices))
        }
        // The high-gain code: each symbol the next code at its length, in the table's order.
        var next: UInt64 = 0
        var entries: [(code: Int, length: Int)] = []
        for entry in WMATables.highGainCode {
            let length = Int(entry & 0xFF)
            entries.append((Int(next >> UInt64(32 - length)), length))
            next += 1 << UInt64(32 - length)
        }
        #expect(next == 1 << 32, "the code is complete")
        #expect(
            Self.roundTrip(WMACode.highGain, entries) == WMATables.highGainCode.map { Int($0 >> 8) }
        )
    }

    @Test("each coefficient code's runs and levels: one entry a symbol past the escape and the end")
    func runsAndLevels() {
        for (index, table) in [
            WMATables.coefficientCode0, WMATables.coefficientCode1, WMATables.coefficientCode2,
            WMATables.coefficientCode3, WMATables.coefficientCode4, WMATables.coefficientCode5
        ].enumerated() {
            #expect(WMACode.runsAndLevels[index].count == table.count)
        }
        #expect(WMACode.runsAndLevels[0][2] == (0, 1) && WMACode.runsAndLevels[0][3] == (1, 1))
    }
}

@Suite("WMA decoder, broken input")
struct WMABrokenInputTests {
    /// A seeded xorshift, so a failure can be run again.
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
    }

    @Test(
        "random bytes in every configuration fail packet by packet, or give whole frames",
        arguments: [
            "lavc-wmav2-44k-32k",
            "lavc-wmav1-22k-24k",
            "minted-wmav2-lsp-44k",
            "minted-wmav2-huffman-22k",
            "minted-wmav1-lsp-32k"
        ]
    )
    func randomBytes(name: String) throws {
        let configuration = try WMAFixtures.open(name).configuration
        var decoder = WMADecoder(configuration)
        var generator = Generator(state: 0x9E37_79B9_7F4A_7C15)
        var failures = 0
        for _ in 0..<300 {
            let object = Data(
                (0..<configuration.blockAlign * 2).map { _ in UInt8.random(
                    in: 0...255,
                    using: &generator
                ) }
            )
            let decoded = decoder.decode(object)
            failures += decoded.failures
            #expect(
                decoded.samples.count % (configuration.frameLength * configuration.channels) == 0
            )
            #expect(decoded.samples.allSatisfy { $0.isFinite })
        }
        // Without the reservoir, random bits often make a frame: any with no channel coded does.
        #expect(failures > 0)
        // The decoder still decodes a real stream after it.
        decoder.reset()
        let opened = try WMAFixtures.open(name)
        let (file, stream) = (opened.file, opened.stream)
        var demuxer = ASFDemuxer(file: file, streams: [stream])
        var after = 0
        while let object = try demuxer.next(track: UInt64(stream.number)) {
            after += decoder.decode(object.data).failures
        }
        #expect(after == 0)
    }

    @Test("an object shorter than a packet decodes to nothing")
    func shortObject() throws {
        let configuration = try WMAFixtures.open("lavc-wmav2-44k-32k").configuration
        var decoder = WMADecoder(configuration)
        let decoded = decoder.decode(Data(count: configuration.blockAlign - 1))
        #expect(decoded.samples.isEmpty && decoded.failures == 0)
    }
}
