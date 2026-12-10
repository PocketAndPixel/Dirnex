// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); nothing here is FFmpeg's.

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
    /// A P-picture's bitplanes, a byte a macroblock: MVTYPEMB, or a B-picture's DIRECTMB, and SKIPMB.
    let fourVector: UnsafeMutablePointer<UInt8>
    let skipped: UnsafeMutablePointer<UInt8>
    /// Each luma block's vector, x then y, `2·columns` blocks to a row, and each macroblock's chroma
    /// vector before FASTUVMC (docs/VC1-VIDEO.md ▸ The loop filter in P-pictures).
    let vectors: UnsafeMutablePointer<Int32>
    let chromaVectors: UnsafeMutablePointer<Int32>
    /// The latest anchor's vector for each macroblock as a B-picture's direct mode takes it (§8.4.5.4),
    /// x then y: a P-picture's, pulled back by Figure 68, or 0 for an intra macroblock or an I-picture.
    let direct: UnsafeMutablePointer<Int32>
    /// A B-picture's forward and backward prediction contexts (§8.4.5.6.1), a vector each for each
    /// macroblock: forward x and y, then backward x and y.
    let contexts: UnsafeMutablePointer<Int32>
    /// A B-picture's second prediction of a macroblock, 16 × 16 luma then two 8 × 8 chroma blocks, to
    /// average with the first.
    let average: UnsafeMutablePointer<UInt8>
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
        // Two anchors, and a B-picture between them.
        frames = (0..<(sequence.maximumBFrames > 0 ? 3 : 2)).map { _ in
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
        direct = allocate(2 * macroblocks, Int32(0))
        contexts = allocate(4 * macroblocks, Int32(0))
        average = allocate(384, UInt8(0))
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
