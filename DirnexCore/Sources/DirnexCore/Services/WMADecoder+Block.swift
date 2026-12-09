import Foundation

extension WMADecoder {
    /// Exponent step *i* + 60 is 10^(*i* ÷ 16), for *i* from −60 to 95 (docs/WINDOWS-MEDIA.md ▸ WMA ▸
    /// Tables: all 156 of FFmpeg's equal these).
    static let steps: [Float] = (-60...95).map { Float(pow(10, Double($0) / 16)) }

    /// FFmpeg's power of ten: 2 to the power x × log₂ 10, in double.
    static func powerOfTen(_ exponent: Double) -> Double {
        exp2(3.321_928_094_887_362_347_87 * exponent)
    }

    /// One block (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Blocks); `true` once it fills the frame.
    mutating func decodeBlock(_ reader: inout WMABitReader) throws -> Bool {
        let configuration = configuration
        try readBlockLengths(&reader)
        let number = configuration.frameBits - blockBits
        guard number < configuration.blockLengthCount else { throw WMAError.invalid("a block length") }
        let length = 1 << blockBits
        guard blockPosition + length <= frameLength else { throw WMAError.invalid(
            "a block past its frame"
        ) }
        if configuration.channels == 2 { midSide = reader.bit() }
        var anyCoded = false
        for channel in 0..<configuration.channels {
            coded[channel] = reader.bit()
            anyCoded = anyCoded || coded[channel]
        }
        if anyCoded { try readSpectrum(&reader, number: number, length: length) }
        transformIntoFrame(number: number, length: length)
        blockPosition += length
        return blockPosition >= frameLength
    }

    private mutating func readBlockLengths(_ reader: inout WMABitReader) throws {
        let configuration = configuration
        guard configuration.usesVariableBlocks else {
            blockBits = configuration.frameBits
            previousBlockBits = configuration.frameBits
            nextBlockBits = configuration.frameBits
            return
        }
        let width = WMAConfiguration.floorLog2(configuration.blockLengthCount - 1) + 1
        func lengthBits() throws -> Int {
            let number = reader.read(width)
            guard number < configuration.blockLengthCount else { throw WMAError.invalid(
                "a block length"
            ) }
            return configuration.frameBits - number
        }
        if resetsBlockLengths {
            resetsBlockLengths = false
            previousBlockBits = try lengthBits()
            blockBits = try lengthBits()
        } else {
            previousBlockBits = blockBits
            blockBits = nextBlockBits
        }
        nextBlockBits = try lengthBits()
    }

    /// Steps 4 to 12 of a block with a coded channel: everything up to the transform.
    private mutating func readSpectrum(_ reader: inout WMABitReader, number: Int, length: Int) throws {
        let configuration = configuration
        let channels = configuration.channels
        let gain = try Self.readTotalGain(&reader)
        let escapeBits = gain < 15 ? 13 : gain < 32 ? 12 : gain < 40 ? 11 : gain < 45 ? 10 : 9
        let sentCount = configuration.lastCoefficient[number] - configuration.firstCoefficient
        var counts = [sentCount, sentCount]
        if configuration.usesNoiseCoding { readNoiseBands(&reader, number: number, counts: &counts) }

        if blockBits == configuration.frameBits || reader.bit() {
            for channel in 0..<channels where coded[channel] {
                if let lsp {
                    readLineSpectralPairs(&reader, lsp: lsp, channel: channel, length: length)
                } else {
                    try readHuffmanExponents(
                        &reader,
                        channel: channel,
                        number: number,
                        length: length
                    )
                }
                exponentsNumber[channel] = number
                hasExponents[channel] = true
            }
        }
        for channel in 0..<channels where coded[channel] && !hasExponents[channel] {
            throw WMAError.invalid("a coded channel with no exponents yet")
        }

        for channel in 0..<channels {
            if coded[channel] {
                try readCoefficients(
                    &reader,
                    channel: channel,
                    count: counts[channel],
                    length: length,
                    escapeBits: escapeBits
                )
            }
            if configuration.version == 1, channels >= 2 { reader.align() }
        }

        var scale = Float(1.0 / Double(length / 2))
        if configuration.version == 1 {
            scale = Float(Double(scale) * Double(length / 2).squareRoot())
        }
        for channel in 0..<channels where coded[channel] {
            buildSpectrum(channel: channel, number: number, length: length, gain: gain, scale: scale)
        }
        if midSide, coded[1] { combineMidSide(length: length) }
    }

    /// Step 4: the total gain, 7 bits at a time while they are all ones.
    private static func readTotalGain(_ reader: inout WMABitReader) throws -> Int {
        var gain = 1
        while true {
            guard reader.left >= 7 else { throw WMAError.invalid("the total gain past the packet") }
            let field = reader.read(7)
            gain += field
            if field != 127 { return gain }
        }
    }

    /// Step 12: mid and side into left and right, the mid taken as silence when it was not coded.
    private mutating func combineMidSide(length: Int) {
        let first = buffers.spectrum, second = buffers.spectrum + Self.maximumBlock
        if !coded[0] {
            first.update(repeating: 0, count: length)
            coded[0] = true
        }
        for index in 0..<length {
            let sum = first[index] + second[index], difference = first[index] - second[index]
            first[index] = sum
            second[index] = difference
        }
    }

    /// Step 7: which high bands are noise, and their gains.
    private mutating func readNoiseBands(
        _ reader: inout WMABitReader,
        number: Int,
        counts: inout [Int]
    ) {
        let bands = configuration.highBands[number]
        for channel in 0..<configuration.channels where coded[channel] {
            for (index, width) in bands.enumerated() {
                let isNoise = reader.bit()
                highBandCoded[channel * 16 + index] = isNoise
                if isNoise { counts[channel] -= width }
            }
        }
        for channel in 0..<configuration.channels where coded[channel] {
            var gain: Int?
            for index in bands.indices where highBandCoded[channel * 16 + index] {
                if let previous = gain {
                    gain = previous + WMACode.highGain.read(&reader) - 18
                } else {
                    gain = reader.read(7) - 19
                }
                highBandGain[channel * 16 + index] = gain!
            }
        }
    }

    /// Huffman-coded exponents (▸ Exponents), filling the bands of block length `number`.
    private mutating func readHuffmanExponents(
        _ reader: inout WMABitReader,
        channel: Int,
        number: Int,
        length: Int
    ) throws {
        let bands = configuration.bandRow(number)
        var band = bands.startIndex
        var filled = 0
        var largest: Float = 0
        let output = buffers.exponents + channel * Self.maximumBlock
        // A band of width 0 fills 4, as FFmpeg's fill does, and a fill never passes the channel's room.
        func fill(_ value: Float) {
            let width = band < bands.endIndex ? bands[band] : 0
            band += 1
            for _ in 0..<(width == 0 ? 4 : width) where filled < Self.maximumBlock {
                output[filled] = value
                filled += 1
            }
        }
        var step: Int
        if configuration.version == 1 {
            step = reader.read(5) + 10
            largest = Self.steps[step + 60]
            fill(largest)
        } else {
            step = 36
        }
        while filled < length {
            step += WMACode.scale.read(&reader) - 60
            guard (-60...95).contains(step) else { throw WMAError.invalid("an exponent out of range") }
            let value = Self.steps[step + 60]
            if value > largest { largest = value }
            fill(value)
        }
        largestExponent[channel] = largest
    }

    /// Exponents from line spectral pairs (▸ Exponents).
    private mutating func readLineSpectralPairs(
        _ reader: inout WMABitReader,
        lsp: WMALineSpectralPairs,
        channel: Int,
        length: Int
    ) {
        // Rows 0, 8 and 9 of the code book hold 8 values and the others 16, one after another.
        let rowStarts = [0, 8, 24, 40, 56, 72, 88, 104, 120, 128]
        let pairs = (0..<10).map { row in
            WMATables.lspCodeBook[rowStarts[row] + reader.read(row == 0 || row >= 8 ? 3 : 4)]
        }
        largestExponent[channel] = lsp.curve(
            pairs,
            count: length,
            into: buffers.exponents + channel * Self.maximumBlock
        )
    }

    /// The coefficients sent for `channel` (▸ Coefficients), each at its position modulo the block's
    /// length.
    private mutating func readCoefficients(
        _ reader: inout WMABitReader,
        channel: Int,
        count: Int,
        length: Int,
        escapeBits: Int
    ) throws {
        let table = channel == 1 && midSide ? 1 : 0
        let code = coefficientCodes[table]
        let entries = runsAndLevels[table]
        let frameBits = configuration.frameBits
        let mask = length - 1
        let values = buffers.sent + channel * Self.maximumBlock
        values.update(repeating: 0, count: length)
        var position = 0
        while position < count {
            let symbol = code.read(&reader)
            if symbol > 1 {
                let entry = entries[symbol]
                position += entry.run
                values[position & mask] = reader.bit() ? entry.level : -entry.level
            } else if symbol == 1 {
                break
            } else {
                let level = reader.read(escapeBits)
                position += reader.read(frameBits)
                values[position & mask] = Float(reader.bit() ? level : -level)
            }
            position += 1
        }
        guard position <= count else { throw WMAError.invalid("coefficients past the block") }
    }
}
