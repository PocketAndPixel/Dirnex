import Accelerate
import Foundation

/// vDSP's type IV DCTs, one a block length, kept for the decoder's life. vDSP reads a setup and never
/// changes it, so decoders copied from one another can share them.
private final class WMADCTSetups: @unchecked Sendable {
    let setups: [OpaquePointer]

    init(lengths: [Int]) {
        setups = lengths.map { vDSP_DCT_CreateSetup(nil, vDSP_Length($0), .IV)! }
    }

    deinit {
        for setup in setups { vDSP_DFT_DestroySetup(setup) }
    }
}

/// WMA's inverse transform and its windows (docs/WINDOWS-MEDIA.md ▸ WMA ▸ The inverse transform, and
/// ▸ Windows), for every block length of a stream.
///
/// The transform is a type IV DCT, which vDSP computes unscaled (measured 2026-12-09 against its sum,
/// within 8 × 10⁻⁸), folded out to 2*L* samples. The core is unoptimised in the app's Debug build,
/// where vDSP is not (docs/NOTES.md ▸ Previews, a decoder in the core).
struct WMATransform: Sendable {
    private let dct: WMADCTSetups
    /// The sine window of each block length, by length number.
    private let windows: [[Float]]
    private let frameBits: Int

    init(frameBits: Int, count: Int) {
        self.frameBits = frameBits
        let lengths = (0..<count).map { (1 << frameBits) >> $0 }
        dct = WMADCTSetups(lengths: lengths)
        windows = lengths.map { length in
            (0..<length).map { index in
                // FFmpeg's sine window: the angle in double, its sine in single precision.
                sinf(Float((Double(index) + 0.5) * (Double.pi / (2.0 * Double(length)))))
            }
        }
    }

    /// The 2*L* samples of the *L* values at `values` into `output`, `scratch` holding *L* in between.
    /// Sample *n* is −1 ÷ 32 768 × Σ value *k* × cos(π ÷ *L* × (*n* + ½ + *L* ÷ 2)(*k* + ½)).
    func inverse(
        _ values: UnsafePointer<Float>,
        number: Int,
        into output: UnsafeMutablePointer<Float>,
        scratch: UnsafeMutablePointer<Float>
    ) {
        let length = (1 << frameBits) >> number
        vDSP_DCT_Execute(dct.setups[number], values, scratch)
        // The DCT's output u gives the 2L samples as −u[n + L/2], then u backwards, then u again.
        let half = length / 2
        let scale: Float = 1.0 / 32768
        for index in 0..<half {
            output[index] = -scale * scratch[index + half]
        }
        for index in 0..<length {
            output[half + index] = scale * scratch[length - 1 - index]
        }
        for index in 0..<half {
            output[half + length + index] = scale * scratch[index]
        }
    }

    /// Window the 2*L* samples at `input` into the frame at `output`, by the lengths of this block and
    /// the ones on either side, each given as `frameBits` less its length number's shift.
    func window(
        _ input: UnsafePointer<Float>,
        into output: UnsafeMutablePointer<Float>,
        blockBits: Int,
        previousBits: Int,
        nextBits: Int
    ) {
        let length = 1 << blockBits
        // The first half: added in, under a window no longer than the previous block's.
        if blockBits <= previousBits {
            windows[frameBits - blockBits].withUnsafeBufferPointer { window in
                for index in 0..<length {
                    output[index] = input[index] * window[index] + output[index]
                }
            }
        } else {
            let previous = 1 << previousBits
            let edge = (length - previous) / 2
            windows[frameBits - previousBits].withUnsafeBufferPointer { window in
                for index in 0..<previous {
                    output[edge + index] = input[edge + index] * window[index] + output[edge + index]
                }
            }
            (output + edge + previous).update(from: input + edge + previous, count: edge)
        }
        // The second half: written, under the window backwards.
        let right = output + length, source = input + length
        if blockBits <= nextBits {
            windows[frameBits - blockBits].withUnsafeBufferPointer { window in
                for index in 0..<length {
                    right[index] = source[index] * window[length - 1 - index]
                }
            }
        } else {
            let next = 1 << nextBits
            let edge = (length - next) / 2
            right.update(from: source, count: edge)
            windows[frameBits - nextBits].withUnsafeBufferPointer { window in
                for index in 0..<next {
                    right[edge + index] = source[edge + index] * window[next - 1 - index]
                }
            }
            (right + edge + next).update(repeating: 0, count: edge)
        }
    }
}

/// Exponents from line spectral pairs (docs/WINDOWS-MEDIA.md ▸ WMA ▸ Exponents), with FFmpeg's tables
/// for the cosine and for raising to the power −¼.
struct WMALineSpectralPairs: Sendable {
    /// 2 cos(π*i* ÷ frame length).
    private let cosines: [Float]
    /// By a single-precision value's exponent byte, and by the top 7 bits of its mantissa.
    private let exponentPowers: [Float]
    private let lineStarts: [Float]
    private let lineSlopes: [Float]

    init(frameLength: Int) {
        let step = Float(Double.pi / Double(frameLength))
        cosines = (0..<frameLength).map { Float(2.0 * cos(Double(step * Float($0)))) }
        exponentPowers = (0..<256).map { exp2f(Float(Double($0 - 126) * -0.25)) }
        var starts = [Float](repeating: 0, count: 128), slopes = [Float](repeating: 0, count: 128)
        var above: Float = 1
        for index in (0..<128).reversed() {
            var value = Float(128 + index) * Float(0.5 / 128)
            value = Float(1 / Double(value).squareRoot().squareRoot())
            starts[index] = 2 * value - above
            slopes[index] = above - value
            above = value
        }
        lineStarts = starts
        lineSlopes = slopes
    }

    /// `value` to the power −¼, as FFmpeg's tables give it: a line between two points of each of 128
    /// steps of the mantissa.
    private func inverseFourthRoot(_ value: Float) -> Float {
        let bits = value.bitPattern
        let exponent = Int(bits >> 23)
        let step = Int(bits >> 16 & 127)
        let position = Float(bitPattern: bits << 7 & 0x7F_FFFF | 127 << 23)
        return exponentPowers[exponent & 255] * (lineStarts[step] + lineSlopes[step] * position)
    }

    /// The curve of `pairs` over `count` values into `output`, returning its largest.
    func curve(_ pairs: [Float], count: Int, into output: UnsafeMutablePointer<Float>) -> Float {
        var largest: Float = 0
        for index in 0..<count {
            // The doc's w, p and q. Each odd j from 1 to 9: q by w less value j − 1, p by w less value j.
            let cosine = cosines[index]
            var qTerm: Float = 0.5 * (cosine - pairs[0])
            var pTerm: Float = 0.5 * (cosine - pairs[1])
            qTerm *= cosine - pairs[2]
            pTerm *= cosine - pairs[3]
            qTerm *= cosine - pairs[4]
            pTerm *= cosine - pairs[5]
            qTerm *= cosine - pairs[6]
            pTerm *= cosine - pairs[7]
            qTerm *= cosine - pairs[8]
            pTerm *= cosine - pairs[9]
            pTerm *= pTerm * (2 - cosine)
            qTerm *= qTerm * (2 + cosine)
            let value = inverseFourthRoot(pTerm + qTerm)
            if value > largest { largest = value }
            output[index] = value
        }
        return largest
    }
}
