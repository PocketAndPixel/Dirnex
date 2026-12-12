import Foundation

/// A decoder of WMA versions 1 and 2 (PLAN.md §M44 ▸ Slice 2), written from docs/WINDOWS-MEDIA.md ▸
/// WMA, which describes FFmpeg's decoder in our own words. FFmpeg's samples are the bar.
///
/// It takes an ASF object at a time and gives its sound as interleaved single precision samples, from
/// −1 to 1: a frame's length of them a channel for every frame the object completes. Like FFmpeg's,
/// its first two frames after a start or a `reset` are not yet sound (▸ Output), which
/// `WMADecodingDemuxer` drops.
public struct WMADecoder: Sendable {
    public let configuration: WMAConfiguration
    let frameLength: Int
    let coefficientCodes: [WMACode]
    let runsAndLevels: [[(run: Int, level: Float)]]
    let noise: [Float]
    let transform: WMATransform
    let lsp: WMALineSpectralPairs?

    // Block state (▸ Blocks).
    var resetsBlockLengths = true
    var blockBits: Int
    var nextBlockBits: Int
    var previousBlockBits: Int
    var blockPosition = 0
    var noiseIndex = 0
    var midSide = false
    var coded = [false, false]

    // Each channel's exponents are kept from block to block, with the length number they were read at.
    var largestExponent: [Float] = [1, 1]
    var exponentsNumber = [0, 0]
    var hasExponents = [false, false]
    var highBandCoded: [Bool]
    var highBandGain: [Int]
    var buffers: WMABuffers

    // The reservoir (▸ Superframes): the bytes held from the packet before, and the bit they start at.
    var held: [UInt8] = []
    var heldBit = 0

    static let maximumBlock = 2048
    static let maximumSuperframe = 32768

    public init(_ configuration: WMAConfiguration) {
        self.configuration = configuration
        frameLength = configuration.frameLength
        blockBits = configuration.frameBits
        nextBlockBits = configuration.frameBits
        previousBlockBits = configuration.frameBits
        let pair = configuration.codePair
        coefficientCodes = [WMACode.coefficients[2 * pair], WMACode.coefficients[2 * pair + 1]]
        runsAndLevels = [WMACode.runsAndLevels[2 * pair], WMACode.runsAndLevels[2 * pair + 1]]
        noise = configuration.usesNoiseCoding ? Self.noiseTable(scale: configuration.noiseScale) : []
        transform = WMATransform(
            frameBits: configuration.frameBits,
            count: configuration.blockLengthCount
        )
        lsp = configuration.usesHuffmanExponents ? nil : WMALineSpectralPairs(
            frameLength: configuration.frameLength
        )
        highBandCoded = [Bool](repeating: false, count: 2 * 16)
        highBandGain = [Int](repeating: 0, count: 2 * 16)
        buffers = WMABuffers(frameLength: configuration.frameLength)
    }

    /// 8 192 noise values (▸ Frames and blocks, the noise table).
    static func noiseTable(scale: Float) -> [Float] {
        let norm = Float(1.0 / Double(Float(1 << 31)) * 3.0.squareRoot() * Double(scale))
        var seed: UInt32 = 1
        return (0..<8192).map { _ in
            seed = seed &* 314_159 &+ 1
            return Float(Int32(bitPattern: seed)) * norm
        }
    }

    /// Start again, as after a seek. As FFmpeg's flush does, this drops the reservoir and nothing else:
    /// the first two frames after it still carry the overlap from before, and are dropped (▸ Output).
    public mutating func reset() {
        held = []
        heldBit = 0
    }

    /// The sound `object` completes, interleaved: every whole block alignment of it is a packet, and a
    /// remainder shorter than one is dropped. A packet that does not decode gives nothing and drops the
    /// reservoir; `failures` counts them.
    public mutating func decode(_ object: Data) -> (samples: [Float], failures: Int) {
        if !isKnownUniquelyReferenced(&buffers) { buffers = buffers.copy() }
        let bytes = [UInt8](object)
        let size = configuration.blockAlign
        var samples: [Float] = []
        var failures = 0
        var start = 0
        while start + size <= bytes.count {
            do {
                samples += try decodePacket(Array(bytes[start..<start + size]))
            } catch {
                held = []
                failures += 1
            }
            start += size
        }
        return (samples, failures)
    }

    /// What the frame still holds once the packets are done: one frame's length a channel, the end of
    /// the sound, as FFmpeg gives at the end (▸ Output).
    public func remainder() -> [Float] {
        interleaved(from: 0)
    }

    /// One packet (▸ Superframes).
    mutating func decodePacket(_ packet: [UInt8]) throws -> [Float] {
        var reader = WMABitReader(packet)
        guard configuration.usesReservoir else {
            try decodeFrame(&reader)
            return takeFrame()
        }
        reader.skip(4)
        var count = reader.read(4) - (held.isEmpty ? 1 : 0)
        if count <= 0 {
            guard count == 0, reader.left > 8 else { throw WMAError.invalid(
                "a superframe with no frames"
            ) }
            guard held.count + packet.count - 1 <= Self.maximumSuperframe else {
                throw WMAError.invalid("a frame longer than the reservoir")
            }
            // The whole packet after its first byte continues the frame the reservoir holds.
            held += packet.dropFirst()
            return []
        }
        let offsetBits = configuration.byteOffsetBits + 3
        let offset = reader.read(offsetBits)
        guard offset <= reader.left else { throw WMAError.invalid("a bit offset past the packet") }
        var samples: [Float] = []
        if !held.isEmpty {
            guard held.count + (offset + 7) / 8 <= Self.maximumSuperframe else {
                throw WMAError.invalid("a frame longer than the reservoir")
            }
            let heldBits = held.count * 8
            var finished = held
            var left = offset
            while left > 7 {
                finished.append(UInt8(reader.read(8)))
                left -= 8
            }
            if left > 0 { finished.append(UInt8(reader.read(left) << (8 - left))) }
            var continued = WMABitReader(finished, limit: heldBits + offset)
            continued.skip(heldBit)
            try decodeFrame(&continued)
            samples += takeFrame()
            count -= 1
        }
        let start = offset + 4 + 4 + offsetBits
        guard start < Self.maximumSuperframe * 8, start <= packet.count * 8 else {
            throw WMAError.invalid("frames starting past the packet")
        }
        var frames = WMABitReader(packet)
        frames.skip(start)
        resetsBlockLengths = true
        for _ in 0..<count {
            try decodeFrame(&frames)
            samples += takeFrame()
        }
        let end = frames.position
        guard end >> 3 <= packet.count else { throw WMAError.invalid(
            "frames running past the packet"
        ) }
        heldBit = end & 7
        held = Array(packet[(end >> 3)...])
        return samples
    }

    /// Decode blocks until they fill the frame.
    mutating func decodeFrame(_ reader: inout WMABitReader) throws {
        blockPosition = 0
        while try !decodeBlock(&reader) {}
    }

    /// The frame just decoded, interleaved, and the second half moved down for the next.
    mutating func takeFrame() -> [Float] {
        let samples = interleaved(from: 0)
        let length = frameLength
        for channel in 0..<configuration.channels {
            let base = buffers.frames + channel * 2 * length
            base.update(from: base + length, count: length)
        }
        return samples
    }

    private func interleaved(from start: Int) -> [Float] {
        let channels = configuration.channels, length = frameLength
        let frames = buffers.frames
        var samples = [Float](repeating: 0, count: length * channels)
        samples.withUnsafeMutableBufferPointer { samples in
            for channel in 0..<channels {
                let source = frames + channel * 2 * length + start
                for index in 0..<length { samples[index * channels + channel] = source[index] }
            }
        }
        return samples
    }
}

/// The decoder's large buffers, as raw memory: the core is unoptimised in the app's Debug build,
/// where every array subscript is checked (docs/NOTES.md ▸ Previews, a decoder in the core).
/// `WMADecoder` copies them before it writes whenever another decoder shares them, so it stays a value.
final class WMABuffers: @unchecked Sendable {
    /// Each channel's exponents, coefficients sent and spectrum, `WMADecoder.maximumBlock` apart.
    let exponents: UnsafeMutablePointer<Float>
    let sent: UnsafeMutablePointer<Float>
    let spectrum: UnsafeMutablePointer<Float>
    /// The last transform's 2*L* samples, which a second channel in mid/side that is not coded takes.
    let transformed: UnsafeMutablePointer<Float>
    /// Room for the transform's type IV DCT.
    let scratch: UnsafeMutablePointer<Float>
    /// Each channel's 2 × frame length samples (▸ Windows).
    let frames: UnsafeMutablePointer<Float>
    let frameLength: Int

    private static var sizes: [Int] {
        let block = WMADecoder.maximumBlock
        return [2 * block, 2 * block, 2 * block, 2 * block, block]
    }

    init(frameLength: Int) {
        self.frameLength = frameLength
        let sizes = Self.sizes
        let made = (sizes + [4 * frameLength]).map { size in
            let pointer = UnsafeMutablePointer<Float>.allocate(capacity: size)
            pointer.initialize(repeating: 0, count: size)
            return pointer
        }
        exponents = made[0]
        sent = made[1]
        spectrum = made[2]
        transformed = made[3]
        scratch = made[4]
        frames = made[5]
    }

    private var all: [(UnsafeMutablePointer<Float>, Int)] {
        zip(
            [exponents, sent, spectrum, transformed, scratch, frames],
            Self.sizes + [4 * frameLength]
        )
        .map { ($0, $1) }
    }

    func copy() -> WMABuffers {
        let copy = WMABuffers(frameLength: frameLength)
        for ((target, _), (source, size)) in zip(copy.all, all) { target.update(
            from: source,
            count: size
        ) }
        return copy
    }

    deinit {
        for (pointer, _) in all { pointer.deallocate() }
    }
}
