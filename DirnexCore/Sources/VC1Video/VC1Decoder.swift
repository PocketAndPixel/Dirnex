// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); nothing here is FFmpeg's.

/// Decodes a WMV3 stream: VC-1's simple and main profiles (ST 421, docs/VC1-VIDEO.md), its I- and
/// P-pictures (PLAN.md §M44 ▸ Slices 3 to 5), with overlap smoothing, range reduction, intensity
/// compensation and macroblock quantizers. A B-picture gives no picture yet, and the tools
/// `VC1Sequence.unsupportedTool` names are not decoded.
public final class VC1Decoder {
    public let sequence: VC1Sequence
    private let buffers: VC1Buffers
    /// Which frame holds the latest reference picture, and whether there is one.
    private var reference = 0
    private var hasReference = false
    /// Whether each frame holds a range-reduced picture, shown scaled up (§8.1.1.4).
    private var reduced = [false, false]
    /// RND (§8.3.7): 1 after a key picture, flipped by each P-picture.
    private var rounding: Int32 = 1
    /// Pictures whose bits ran out or broke a code before their last macroblock.
    public private(set) var damagedPictures = 0

    /// A decoder for a picture `width` × `height` under the sequence header in `configuration`, or nil
    /// when the header is not a simple- or main-profile one or names a tool this decoder cannot read.
    public init?(width: Int, height: Int, configuration: [UInt8]) {
        guard let sequence = VC1Sequence(width: width, height: height, configuration: configuration),
              sequence.unsupportedTool == nil
        else { return nil }
        self.sequence = sequence
        buffers = VC1Buffers(sequence: sequence)
    }

    /// True when the configuration's sequence uses only tools this decoder reads.
    public static func supports(width: Int, height: Int, configuration: [UInt8]) -> Bool {
        VC1Sequence(width: width, height: height, configuration: configuration)?.unsupportedTool == nil
    }

    /// Decodes one picture. Returns it, or nil for a B-picture, a P-picture with no picture before it,
    /// or a damaged header. A picture of one byte or none is a skipped one (§7.1.1.4), which repeats
    /// the reference.
    public func decode(_ packet: [UInt8]) -> VC1Picture? {
        guard packet.count > 1 else { return hasReference ? picture(reference) : nil }
        return packet.withUnsafeBytes { raw -> VC1Picture? in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            // PTYPE sets RND whether or not the rest of the header reads.
            var peek = reader
            peek.skip((sequence.frameInterpolation ? 1 : 0) + 2 + (sequence.rangeReduction ? 1 : 0))
            if peek.readBit() { rounding ^= 1 } else { rounding = 1 }
            guard let header = VC1PictureHeader(&reader, sequence: sequence, buffers: buffers) else { return nil }
            switch header.kind {
            case .intra:
                let target = hasReference ? 1 - reference : reference
                decodeIntra(header, &reader, into: target)
                reduced[target] = header.rangeReduced
                reference = target
                hasReference = true
                return picture(target)
            case .predicted:
                guard hasReference, let inter = header.inter else { return nil }
                prepareReference(header, inter)
                let target = 1 - reference, overlapped = overlaps(header)
                var picture = VC1PredictedPicture(
                    buffers: buffers, frame: buffers.frames[target],
                    reference: buffers.frames[reference],
                    header: header, inter: inter, rounding: rounding,
                    fastChroma: sequence.fastChromaMotion, overlapped: overlapped
                )
                if !picture.decode(&reader) { damagedPictures += 1 }
                if overlapped { buffers.frames[target].smooth(buffers, predicted: true) }
                if sequence.loopFilter { buffers.frames[target].filterPredicted(
                    buffers,
                    quantizer: header.quantizer
                ) }
                reduced[target] = header.rangeReduced
                reference = target
                return self.picture(target)
            case .bidirectionalIntra, .bidirectional:
                return nil
            }
        }
    }

    /// Forgets the reference picture, as after a seek.
    public func reset() {
        hasReference = false
    }

    /// Overlap smoothing applies to the picture (§8.5.1): OVERLAP, and PQUANT 9 or more whatever HALFQP.
    private func overlaps(_ header: VC1PictureHeader) -> Bool {
        sequence.overlap && header.quantizer >= 9
    }

    /// Readies the reference for a P-picture, in place, as the later pictures that predict from it see it
    /// too: scaled to the P-picture's range when the two differ (§8.3.4.11), then remapped by intensity
    /// compensation (§8.3.8).
    private func prepareReference(_ header: VC1PictureHeader, _ inter: VC1InterHeader) {
        let source = buffers.frames[reference]
        if header.rangeReduced != reduced[reference] {
            source.scaleRange(buffers, down: header.rangeReduced)
            reduced[reference] = header.rangeReduced
        }
        if let intensity = inter.intensity { source.compensateIntensity(buffers, intensity) }
    }

    private func decodeIntra(
        _ header: VC1PictureHeader,
        _ reader: inout VC1BitReader,
        into target: Int
    ) {
        let overlapped = overlaps(header)
        var picture = VC1IntraPicture(
            buffers: buffers,
            frame: buffers.frames[target],
            header: header,
            overlapped: overlapped
        )
        if !picture.decode(&reader) { damagedPictures += 1 }
        if overlapped { buffers.frames[target].smooth(buffers, predicted: false) }
        if sequence.loopFilter { buffers.frames[target].filterIntra(
            buffers,
            quantizer: header.quantizer
        ) }
    }

    /// A frame cut to the sequence's size, scaled up when its picture is range-reduced (§8.1.1.4).
    private func picture(_ index: Int) -> VC1Picture {
        let frame = buffers.frames[index], scaled = reduced[index]
        let width = sequence.width, height = sequence.height
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        func cut(_ plane: UnsafeMutablePointer<UInt8>, _ stride: Int, _ columns: Int, _ rows: Int) -> [
            UInt8
        ] {
            var samples = [UInt8](unsafeUninitializedCapacity: columns * rows) { out, count in
                for row in 0..<rows {
                    (out.baseAddress! + row * columns).update(
                        from: plane + row * stride,
                        count: columns
                    )
                }
                count = columns * rows
            }
            if scaled {
                VC1Range.up.withUnsafeBufferPointer { up in
                    for index in samples.indices {
                        samples[index] = up[Int(samples[index])]
                    }
                }
            }
            return samples
        }
        return VC1Picture(
            width: width,
            height: height,
            luma: cut(frame.luma, buffers.lumaStride, width, height),
            cb: cut(frame.cb, buffers.chromaStride, chromaWidth, chromaHeight),
            cr: cut(frame.cr, buffers.chromaStride, chromaWidth, chromaHeight)
        )
    }
}

/// A decoded picture in 4:2:0: a full-size luma plane and two chroma planes of half the width and
/// height, rounded up, each packed with no padding.
public struct VC1Picture: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let luma: [UInt8]
    public let cb: [UInt8]
    public let cr: [UInt8]
}

/// One picture's three planes, in whole macroblocks.
struct VC1Frame {
    let luma: UnsafeMutablePointer<UInt8>
    let cb: UnsafeMutablePointer<UInt8>
    let cr: UnsafeMutablePointer<UInt8>

    /// The I-picture loop filter over all three planes (§8.6.1), at PQUANT.
    func filterIntra(_ buffers: VC1Buffers, quantizer: Int) {
        VC1LoopFilter.filterIntra(
            luma, stride: buffers.lumaStride, width: buffers.lumaStride, height: buffers.lumaRows,
            quantizer: quantizer
        )
        for plane in [cb, cr] {
            VC1LoopFilter.filterIntra(
                plane, stride: buffers.chromaStride, width: buffers.chromaStride,
                height: buffers.lumaRows / 2, quantizer: quantizer
            )
        }
    }
}

extension VC1Frame {
    /// Overlap smoothing (§8.5) of the intra blocks in `buffers.smoothing`, written into the frame:
    /// every block of an I-picture, or the intra blocks of a P-picture.
    func smooth(_ buffers: VC1Buffers, predicted: Bool) {
        VC1Overlap.smooth(
            buffers.smoothing(0), into: luma, columns: 2 * buffers.columns, rows: 2 * buffers.rows,
            intra: predicted ? UnsafePointer(buffers.lumaEdges) : nil
        )
        let chroma = buffers.columns * buffers.rows
        for (plane, samples) in [cb, cr].enumerated() {
            VC1Overlap.smooth(
                buffers.smoothing(1 + plane), into: samples, columns: buffers.columns,
                rows: buffers.rows,
                intra: predicted ? UnsafePointer(buffers.chromaEdges + plane * chroma) : nil
            )
        }
    }

    /// The P-picture loop filter over all three planes (§8.6.2), at PQUANT.
    func filterPredicted(_ buffers: VC1Buffers, quantizer: Int) {
        VC1LoopFilter.filterPredicted(
            luma, stride: buffers.lumaStride, columns: 2 * buffers.columns, rows: 2 * buffers.rows,
            edges: buffers.lumaEdges, vectors: buffers.vectors, quantizer: quantizer
        )
        let chroma = buffers.columns * buffers.rows
        for (plane, samples) in [cb, cr].enumerated() {
            VC1LoopFilter.filterPredicted(
                samples, stride: buffers.chromaStride, columns: buffers.columns, rows: buffers.rows,
                edges: buffers.chromaEdges + plane * chroma, vectors: buffers.chromaVectors,
                quantizer: quantizer
            )
        }
    }
}

/// The decoder's memory for one sequence, allocated once.
final class VC1Buffers {
    let columns: Int
    let rows: Int
    /// The planes' widths in samples, which are their strides, and the luma plane's height.
    let lumaStride: Int
    let chromaStride: Int
    let lumaRows: Int
    let frames: [VC1Frame]
    /// Per luma block, `2·columns` to a row: the quantized DC, whether AC coefficients were coded, and
    /// the first row's and first column's seven quantized AC coefficients (row, then column).
    let lumaDC: UnsafeMutablePointer<Int32>
    let lumaCoded: UnsafeMutablePointer<UInt8>
    let lumaAC: UnsafeMutablePointer<Int32>
    /// The same per chroma block, `columns` to a row, Cb then Cr.
    let chromaDC: UnsafeMutablePointer<Int32>
    let chromaAC: UnsafeMutablePointer<Int32>
    /// One block's coefficients, then its residuals.
    let block: UnsafeMutablePointer<Int32>
    /// The normal, horizontal and vertical intra scans (Tables 233 to 235), 64 each.
    let scans: UnsafeMutablePointer<UInt8>
    /// The inter 8×8, 8×4, 4×8 and 4×4 scans (Tables 236 to 239), 64, 32, 32 and 16.
    let interScans: UnsafeMutablePointer<UInt8>
    /// A P-picture's bitplanes, a byte a macroblock: MVTYPEMB and SKIPMB.
    let fourVector: UnsafeMutablePointer<UInt8>
    let skipped: UnsafeMutablePointer<UInt8>
    /// Each luma block's vector, x then y, `2·columns` blocks to a row, and each macroblock's chroma
    /// vector before FASTUVMC (docs/VC1-VIDEO.md ▸ The loop filter in P-pictures).
    let vectors: UnsafeMutablePointer<Int32>
    let chromaVectors: UnsafeMutablePointer<Int32>
    /// A P-picture's facts about each block, a byte a block (`VC1Edges`): per luma block, `2·columns`
    /// to a row, then per Cb block and per Cr block, `columns` to a row.
    let lumaEdges: UnsafeMutablePointer<UInt8>
    let chromaEdges: UnsafeMutablePointer<UInt8>
    /// A P-picture's double_quant for each intra block, laid out as `lumaDC` and `chromaDC`, to scale
    /// it as a predictor for a block at another (§8.1.3.9).
    let lumaSteps: UnsafeMutablePointer<UInt8>
    let chromaSteps: UnsafeMutablePointer<UInt8>
    /// Under OVERLAP, intra blocks' inverse transform output before 128 is added, in three planes laid
    /// out as a frame's (`smoothing(_:)`).
    private let signed: UnsafeMutablePointer<Int16>
    let motion: VC1MotionScratch
    private let allocations: [UnsafeMutableRawPointer]

    init(sequence: VC1Sequence) {
        columns = sequence.macroblockColumns
        rows = sequence.macroblockRows
        lumaStride = columns * 16
        chromaStride = columns * 8
        lumaRows = rows * 16
        var allocations: [UnsafeMutableRawPointer] = []
        func allocate<T>(_ count: Int, _ value: T) -> UnsafeMutablePointer<T> {
            let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
            pointer.initialize(repeating: value, count: count)
            allocations.append(UnsafeMutableRawPointer(pointer))
            return pointer
        }
        let lumaSize = lumaStride * lumaRows
        frames = (0..<2).map { _ in
            VC1Frame(
                luma: allocate(lumaSize, UInt8(128)),
                cb: allocate(lumaSize / 4, UInt8(128)),
                cr: allocate(lumaSize / 4, UInt8(128))
            )
        }
        let lumaBlocks = 4 * columns * rows
        lumaDC = allocate(lumaBlocks, Int32(0))
        lumaCoded = allocate(lumaBlocks, UInt8(0))
        lumaAC = allocate(14 * lumaBlocks, Int32(0))
        chromaDC = allocate(2 * columns * rows, Int32(0))
        chromaAC = allocate(28 * columns * rows, Int32(0))
        block = allocate(64, Int32(0))
        scans = allocate(192, UInt8(0))
        scans.update(
            from: VC1Tables.intraNormalScan + VC1Tables.intraHorizontalScan + VC1Tables.intraVerticalScan,
            count: 192
        )
        interScans = allocate(144, UInt8(0))
        interScans.update(
            from: VC1Tables.interScan8x8 + VC1Tables.interScan8x4 + VC1Tables.interScan4x8
                + VC1Tables.interScan4x4,
            count: 144
        )
        let macroblocks = columns * rows
        fourVector = allocate(macroblocks, UInt8(0))
        skipped = allocate(macroblocks, UInt8(0))
        vectors = allocate(2 * lumaBlocks, Int32(0))
        chromaVectors = allocate(2 * macroblocks, Int32(0))
        lumaEdges = allocate(lumaBlocks, UInt8(0))
        chromaEdges = allocate(2 * macroblocks, UInt8(0))
        lumaSteps = allocate(lumaBlocks, UInt8(0))
        chromaSteps = allocate(2 * macroblocks, UInt8(0))
        signed = allocate(sequence.overlap ? lumaSize * 3 / 2 : 1, Int16(0))
        motion = VC1MotionScratch(
            window: allocate(19 * 19, UInt8(0)),
            filtered: allocate(16 * 19, Int32(0))
        )
        self.allocations = allocations
    }

    /// Plane `plane` of the overlap samples: luma, Cb or Cr.
    func smoothing(_ plane: Int) -> UnsafeMutablePointer<Int16> {
        let lumaSize = lumaStride * lumaRows
        return signed + (plane == 0 ? 0 : plane == 1 ? lumaSize : lumaSize * 5 / 4)
    }

    deinit {
        for allocation in allocations {
            allocation.deallocate()
        }
    }
}
