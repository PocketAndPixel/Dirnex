// Written from docs/MSMPEG4-VIDEO.md, which describes FFmpeg's decoder in our own words. Nothing
// here is translated from FFmpeg's code; the numbers behind it are FFmpeg's, in VC1Tables and
// MSMPEG4Tables (NOTICE).

import MPEG4Video

/// A decoder of Microsoft's MPEG-4 version 3 (docs/MSMPEG4-VIDEO.md), the picture of ASF files tagged
/// `MP43` and of AVI files tagged DivX 3, or of WMV1 (▸ WMV1): key pictures and P-pictures, each given
/// in the order it is stored, since there are no B-pictures.
public final class MSMPEG4Decoder {
    public let width: Int
    public let height: Int
    public let version: MSMPEG4Version
    /// Pictures with a macroblock that could not be decoded or a coefficient past a block's end
    /// (docs/MSMPEG4-VIDEO.md ▸ Damage), over every picture this decoder has made.
    public private(set) var damagedPictures = 0
    let buffers: MSMPEG4Buffers
    /// Which of the two frames holds the latest picture, and whether there is one.
    private var latest = 0
    private var hasPicture = false
    /// The rows in each band, from the latest key picture (▸ Slices).
    private var bandRows: Int
    /// The rounding flip-flop from the end of the latest key picture (▸ The end of a key picture), or
    /// from its header in WMV1.
    private(set) var flipFlop = false
    /// The bit rate the latest WMV1 key picture's header gave (▸ WMV1 ▸ Its header).
    private var bitRate = 0
    /// Whether the latest picture's prediction left out rounding (▸ P-pictures ▸ Prediction): a key
    /// picture sets it, and each P-picture takes its turn from it.
    private(set) var withoutRounding = true

    /// A decoder of `version` for pictures `width` × `height`, or nil for a size no file holds.
    public init?(width: Int, height: Int, version: MSMPEG4Version = .v3) {
        guard (1...8192).contains(width), (1...8192).contains(height) else { return nil }
        self.width = width
        self.height = height
        self.version = version
        buffers = MSMPEG4Buffers(width: width, height: height, version: version)
        bandRows = buffers.rows
    }

    /// Decodes one packet. Returns the picture, or nil for a packet too small to be one, a damaged
    /// header, or a P-picture with no key picture before it.
    public func decode(_ packet: [UInt8]) -> VC1Picture? {
        // ▸ Pictures: a packet whose bits, times eight, are fewer than the macroblocks.
        guard packet.count &* 64 >= buffers.total else { return nil }
        return packet.withUnsafeBytes { raw -> VC1Picture? in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            guard let header = MSMPEG4PictureHeader(
                &reader,
                version: version,
                bitRate: bitRate,
                area: width &* height
            ) else { return nil }
            let key = header.kind == .key
            if key {
                bandRows = header.bandRows(rows: buffers.rows)
                withoutRounding = true
                if version == .wmv1 {
                    bitRate = header.bitRate
                    flipFlop = header.flipFlop
                }
            } else {
                // ▸ Prediction ▸ Rounding: each P-picture's header takes its turn.
                withoutRounding = flipFlop ? !withoutRounding : false
                guard hasPicture else { return nil }
            }
            let current = 1 &- latest
            var picture = MSMPEG4PictureDecoder(
                buffers: buffers, frame: buffers.frames[current], header: header, reader: reader,
                bandRows: bandRows
            )
            let failed = key
                ? picture.decodeKeyPicture()
                : picture.decodePredictedPicture(
                    from: buffers.frames[latest],
                    rounding: withoutRounding ? 0 : 1
                )
            if let failed { conceal(from: failed, into: current) }
            if failed != nil || picture.damaged { damagedPictures += 1 }
            if key, version == .v3 { readEnding(&picture.reader) }
            latest = current
            hasPicture = true
            return output(buffers.frames[current])
        }
    }

    /// Forgets the pictures before, as after a seek: the next picture has to be a key picture.
    public func reset() {
        hasPicture = false
        bandRows = buffers.rows
        flipFlop = false
        bitRate = 0
        withoutRounding = true
    }

    /// ▸ The end of a key picture: the bits after the last macroblock.
    private func readEnding(_ reader: inout VC1BitReader) {
        let left = reader.bitCount &- reader.position
        if left >= 17, left < 25 {
            reader.skip(16)
            flipFlop = reader.readBit()
        } else if left < 17 {
            flipFlop = false
        }
    }

    /// ▸ Damage: macroblocks from `first` on are the latest picture's, or grey with none.
    private func conceal(from first: Int, into index: Int) {
        let target = buffers.frames[index]
        let source = hasPicture ? buffers.frames[latest] : nil
        for number in first..<buffers.total {
            let row = number / buffers.columns, column = number - row * buffers.columns
            for plane in 0..<3 {
                let size = plane == 0 ? 16 : 8
                let stride = plane == 0 ? buffers.lumaStride : buffers.chromaStride
                let offset = row &* size &* stride &+ column &* size
                for line in 0..<size {
                    let at = target.plane(plane) + (offset &+ line &* stride)
                    if let source {
                        at.update(
                            from: source.plane(plane) + (offset &+ line &* stride),
                            count: size
                        )
                    } else {
                        at.update(repeating: 128, count: size)
                    }
                }
            }
        }
    }

    /// The frame cut to the picture's size.
    private func output(_ frame: MSMPEG4Frame) -> VC1Picture {
        func cut(_ plane: UnsafeMutablePointer<UInt8>, _ stride: Int, _ width: Int, _ height: Int) -> [
            UInt8
        ] {
            [UInt8](unsafeUninitializedCapacity: width * height) { out, count in
                for row in 0..<height {
                    (out.baseAddress! + row * width).update(from: plane + row * stride, count: width)
                }
                count = width * height
            }
        }
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        return VC1Picture(
            width: width,
            height: height,
            luma: cut(frame.luma, buffers.lumaStride, width, height),
            cb: cut(frame.cb, buffers.chromaStride, chromaWidth, chromaHeight),
            cr: cut(frame.cr, buffers.chromaStride, chromaWidth, chromaHeight)
        )
    }
}

/// One picture's three planes, in whole macroblocks.
struct MSMPEG4Frame {
    let luma: UnsafeMutablePointer<UInt8>
    let cb: UnsafeMutablePointer<UInt8>
    let cr: UnsafeMutablePointer<UInt8>

    func plane(_ index: Int) -> UnsafeMutablePointer<UInt8> {
        index == 0 ? luma : index == 1 ? cb : cr
    }
}

/// The decoder's memory for one picture size, allocated once.
///
/// Blocks are numbered in one run: the luma blocks row by row, two to a macroblock each way, then the
/// Cb blocks and the Cr blocks, one to a macroblock (▸ DC, ▸ AC prediction).
final class MSMPEG4Buffers {
    let version: MSMPEG4Version
    let columns: Int
    let rows: Int
    let total: Int
    let lumaStride: Int
    let chromaStride: Int
    let frames: [MSMPEG4Frame]
    /// Per macroblock: 1 when it is intra in the picture being decoded.
    let intra: UnsafeMutablePointer<UInt8>
    /// Per block: its DC level times its step.
    let dc: UnsafeMutablePointer<Int32>
    /// Per block: its first column after prediction, then its first row, 7 levels each.
    let ac: UnsafeMutablePointer<Int16>
    /// Per luma block: its pattern bit after prediction, for key pictures.
    let coded: UnsafeMutablePointer<UInt8>
    /// Per macroblock: its vector's x and y in half samples, (0, 0) when it has none.
    let vectors: UnsafeMutablePointer<Int16>
    /// The four scans, 64 places each, as the version takes them: an intra block's without AC
    /// prediction, one predicted from the left, one predicted from above, and an inter block's
    /// (▸ AC prediction, ▸ WMV1 ▸ Its coefficients).
    let scans: UnsafeMutablePointer<Int32>
    /// One block's coefficients, and the transform's output.
    let block: UnsafeMutablePointer<Int16>
    let scratch: UnsafeMutablePointer<Int32>
    private let allocations: [UnsafeMutableRawPointer]

    init(width: Int, height: Int, version: MSMPEG4Version) {
        self.version = version
        columns = (width + 15) / 16
        rows = (height + 15) / 16
        total = columns * rows
        lumaStride = columns * 16
        chromaStride = columns * 8
        var allocations: [UnsafeMutableRawPointer] = []
        func allocate<T>(_ count: Int, _ value: T) -> UnsafeMutablePointer<T> {
            let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
            pointer.initialize(repeating: value, count: count)
            allocations.append(UnsafeMutableRawPointer(pointer))
            return pointer
        }
        let lumaSize = lumaStride * rows * 16
        let total = total
        frames = (0..<2).map { _ in
            MSMPEG4Frame(
                luma: allocate(lumaSize, UInt8(128)),
                cb: allocate(lumaSize / 4, UInt8(128)),
                cr: allocate(lumaSize / 4, UInt8(128))
            )
        }
        intra = allocate(total, UInt8(0))
        dc = allocate(6 * total, Int32(1024))
        ac = allocate(14 * 6 * total, Int16(0))
        coded = allocate(4 * total, UInt8(0))
        vectors = allocate(2 * total, Int16(0))
        scans = allocate(256, Int32(0))
        switch version {
        case .v3:
            // The zigzag, the alternate vertical and the alternate horizontal scan, then the zigzag.
            scans.update(from: MPEG4Tables.scans + MPEG4Tables.scans[0..<64], count: 256)
        case .wmv1:
            let wmv1 = VC1Tables.intraNormalScan + VC1Tables.intraVerticalScan
                + VC1Tables.intraHorizontalScan + VC1Tables.interScan8x8
            scans.update(from: wmv1.map(Int32.init), count: 256)
        }
        block = allocate(64, Int16(0))
        scratch = allocate(64, Int32(0))
        self.allocations = allocations
    }

    deinit {
        for allocation in allocations {
            allocation.deallocate()
        }
    }
}
