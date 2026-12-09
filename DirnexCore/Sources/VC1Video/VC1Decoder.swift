// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); nothing here is FFmpeg's.

/// Decodes a WMV3 stream: VC-1's simple and main profiles (ST 421, docs/VC1-VIDEO.md). This slice
/// decodes I-pictures (PLAN.md §M44 ▸ Slice 3); a P- or B-picture gives no picture yet, and the
/// tools `VC1Sequence.unsupportedTool` names are not decoded.
public final class VC1Decoder {
    public let sequence: VC1Sequence
    private let buffers: VC1Buffers
    /// Which frame holds the latest reference picture, and whether there is one.
    private var reference = 0
    private var hasReference = false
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

    /// Decodes one picture. Returns it, or nil for a picture this slice does not decode or a damaged
    /// header. A picture of one byte or none is a skipped one (§7.1.1.4), which repeats the reference.
    public func decode(_ packet: [UInt8]) -> VC1Picture? {
        guard packet.count > 1 else { return hasReference ? picture(reference) : nil }
        return packet.withUnsafeBytes { raw -> VC1Picture? in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            guard let header = VC1PictureHeader(&reader, sequence: sequence) else { return nil }
            switch header.kind {
            case .intra:
                let target = hasReference ? 1 - reference : reference
                decodeIntra(header, &reader, into: target)
                reference = target
                hasReference = true
                return picture(target)
            case .bidirectionalIntra, .predicted, .bidirectional:
                return nil
            }
        }
    }

    /// Forgets the reference picture, as after a seek.
    public func reset() {
        hasReference = false
    }

    private func decodeIntra(
        _ header: VC1PictureHeader,
        _ reader: inout VC1BitReader,
        into target: Int
    ) {
        var picture = VC1IntraPicture(
            buffers: buffers,
            frame: buffers.frames[target],
            header: header
        )
        if !picture.decode(&reader) { damagedPictures += 1 }
        if sequence.loopFilter { buffers.frames[target].filterIntra(
            buffers,
            quantizer: header.quantizer
        ) }
    }

    /// A frame cut to the sequence's size.
    private func picture(_ index: Int) -> VC1Picture {
        let frame = buffers.frames[index]
        let width = sequence.width, height = sequence.height
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        func cut(_ plane: UnsafeMutablePointer<UInt8>, _ stride: Int, _ columns: Int, _ rows: Int) -> [
            UInt8
        ] {
            [UInt8](unsafeUninitializedCapacity: columns * rows) { out, count in
                for row in 0..<rows {
                    (out.baseAddress! + row * columns).update(
                        from: plane + row * stride,
                        count: columns
                    )
                }
                count = columns * rows
            }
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
        self.allocations = allocations
    }

    deinit {
        for allocation in allocations {
            allocation.deallocate()
        }
    }
}
