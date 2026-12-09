import Foundation

extension WMADecoder {
    /// `channel`'s spectrum from its coefficients and exponents (docs/WINDOWS-MEDIA.md ▸ WMA ▸ The
    /// spectrum). The exponent for coefficient *i* counted from a band's start is at *i* shifted left
    /// by this block's length number and right by the exponents' own, the band's start shifted the
    /// same way.
    mutating func buildSpectrum(channel: Int, number: Int, length: Int, gain: Int, scale: Float) {
        let configuration = configuration
        let own = exponentsNumber[channel]
        let exponents = buffers.exponents + channel * Self.maximumBlock
        let sent = buffers.sent + channel * Self.maximumBlock
        let output = buffers.spectrum + channel * Self.maximumBlock
        let first = configuration.firstCoefficient
        let last = configuration.lastCoefficient[number]
        var multiplier = Float(
            Self.powerOfTen(Double(gain) * 0.05) / Double(largestExponent[channel])
        )
        multiplier *= scale

        guard configuration.usesNoiseCoding else {
            // Here the exponents count from position 0, not from the first coded coefficient.
            output.update(repeating: 0, count: first)
            for index in 0..<last - first {
                output[first + index] = sent[index] * exponents[(index << number) >> own] * multiplier
            }
            (output + last).update(repeating: 0, count: length - last)
            return
        }

        let bands = configuration.highBands[number]
        let isNoise = Array(highBandCoded[channel * 16..<channel * 16 + 16])
        let (powers, lastNoiseBand) = noisePowers(
            channel: channel,
            number: number,
            exponents: exponents
        )
        let bandGains = Array(highBandGain[channel * 16..<channel * 16 + 16])
        let largest = largestExponent[channel], noiseScale = configuration.noiseScale
        let highStart = configuration.highBandStart[number]
        var noiseAt = noiseIndex
        let table = noise
        table.withUnsafeBufferPointer { table in
            let table = table.baseAddress!
            var at = 0
            func nextNoise() -> Float {
                let value = table[noiseAt]
                noiseAt = (noiseAt + 1) & 8191
                return value
            }
            for index in 0..<first {
                output[at] = nextNoise() * exponents[(index << number) >> own] * multiplier
                at += 1
            }

            // From the first coded coefficient to the high bands' start, then each high band.
            var exponent = (first << number) >> own
            var sentAt = 0
            for band in -1..<bands.count {
                let width = band < 0 ? highStart - first : bands[band]
                if band >= 0, isNoise[band] {
                    var bandMultiplier = Float(
                        Double(powers[band] / powers[lastNoiseBand]).squareRoot()
                    )
                    bandMultiplier = Float(
                        Double(bandMultiplier) * Self.powerOfTen(Double(bandGains[band]) * 0.05)
                    )
                    bandMultiplier /= largest * noiseScale
                    bandMultiplier *= scale
                    for index in 0..<width {
                        output[at] = nextNoise() * exponents[exponent + (index << number) >> own] * bandMultiplier
                        at += 1
                    }
                } else {
                    for index in 0..<width {
                        let value = sent[sentAt] + nextNoise()
                        output[at] = value * exponents[exponent + (index << number) >> own] * multiplier
                        sentAt += 1
                        at += 1
                    }
                }
                exponent += (width << number) >> own
            }

            // Past the last coded coefficient: noise at the exponent just before where the bands ended.
            let tail = multiplier * exponents[exponent + (-(1 << number) >> own)]
            for _ in last..<length {
                output[at] = nextNoise() * tail
                at += 1
            }
        }
        noiseIndex = noiseAt
    }

    /// The power of each of `channel`'s noise bands, the mean of its exponents squared, and the last
    /// noise band's number.
    private func noisePowers(
        channel: Int,
        number: Int,
        exponents: UnsafeMutablePointer<Float>
    ) -> (powers: [Float], last: Int) {
        let own = exponentsNumber[channel]
        let bands = configuration.highBands[number]
        var powers = [Float](repeating: 0, count: bands.count)
        var last = 0
        var exponent = (configuration.highBandStart[number] << number) >> own
        for (band, width) in bands.enumerated() {
            if highBandCoded[channel * 16 + band] {
                var sum: Float = 0
                for index in 0..<width {
                    let value = exponents[exponent + (index << number) >> own]
                    sum += value * value
                }
                powers[band] = sum / Float(width)
                last = band
            }
            exponent += (width << number) >> own
        }
        return (powers, last)
    }

    /// Step 13: each channel's transform, windowed into the frame (▸ The inverse transform, ▸ Windows).
    /// A channel not coded takes silence, except the second in mid/side, which takes the first's.
    func transformIntoFrame(number: Int, length: Int) {
        let start = frameLength / 2 + blockPosition - length / 2
        let output = buffers.transformed
        for channel in 0..<configuration.channels {
            if coded[channel] {
                transform.inverse(
                    buffers.spectrum + channel * Self.maximumBlock,
                    number: number,
                    into: output,
                    scratch: buffers.scratch
                )
            } else if !(midSide && channel == 1) {
                output.update(repeating: 0, count: 2 * Self.maximumBlock)
            }
            transform.window(
                output,
                into: buffers.frames + channel * 2 * frameLength + start,
                blockBits: blockBits,
                previousBits: previousBlockBits,
                nextBits: nextBlockBits
            )
        }
    }
}
