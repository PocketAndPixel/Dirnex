// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ Range reduction and ▸ Intensity compensation);
// nothing here is FFmpeg's.

/// LUMSCALE and LUMSHIFT (ST 421 §7.1.1.34 and §7.1.1.35), each 6 bits: intensity compensation's
/// mapping of the reference picture.
struct VC1Intensity: Equatable {
    let scale: Int
    let shift: Int

    /// LUTY, then LUTUV (§8.3.8, Figure 67): 256 entries each.
    var table: [UInt8] {
        let iScale: Int, iShift: Int
        if scale == 0 {
            iScale = -64
            iShift = 255 * 64 - shift * 2 * 64 + (shift > 31 ? 128 * 64 : 0)
        } else {
            iScale = scale + 32
            iShift = shift > 31 ? shift * 64 - 64 * 64 : shift * 64
        }
        func clip(_ value: Int) -> UInt8 {
            UInt8(min(max(value, 0), 255))
        }
        return (0..<256).map { clip((iScale * $0 + iShift + 32) >> 6) }
            + (0..<256).map { clip((iScale * ($0 - 128) + 128 * 64 + 32) >> 6) }
    }
}

/// Range reduction's scalings (§8.1.1.4 and §8.3.4.11), the same for all three planes: a picture
/// coded at half range is shown scaled up, and a reference whose range differs from the picture
/// predicted from it is scaled first.
enum VC1Range {
    /// `clip((Y − 128) · 2 + 128)`.
    static let up: [UInt8] = (0..<256).map { UInt8(min(max(($0 - 128) * 2 + 128, 0), 255)) }
    /// `((Y − 128) >> 1) + 128`.
    static let down: [UInt8] = (0..<256).map { UInt8((($0 - 128) >> 1) + 128) }
}

extension VC1Frame {
    /// Maps every sample in place, luma through `luma` and both chroma planes through `chroma`, 256
    /// entries each.
    func remap(_ buffers: VC1Buffers, luma: UnsafePointer<UInt8>, chroma: UnsafePointer<UInt8>) {
        let lumaSize = buffers.lumaStride * buffers.lumaRows
        for index in 0..<lumaSize {
            self.luma[index] = luma[Int(self.luma[index])]
        }
        for plane in [cb, cr] {
            for index in 0..<lumaSize / 4 {
                plane[index] = chroma[Int(plane[index])]
            }
        }
    }

    /// Intensity compensation (§8.3.8): the reference remapped before the picture predicts from it.
    func compensateIntensity(_ buffers: VC1Buffers, _ intensity: VC1Intensity) {
        intensity.table.withUnsafeBufferPointer { table in
            remap(buffers, luma: table.baseAddress!, chroma: table.baseAddress! + 256)
        }
    }

    /// A reference scaled to the range of the P-picture predicted from it (§8.3.4.11): down when only
    /// the P-picture is range-reduced, up when only the reference is.
    func scaleRange(_ buffers: VC1Buffers, down: Bool) {
        (down ? VC1Range.down : VC1Range.up).withUnsafeBufferPointer { table in
            remap(buffers, luma: table.baseAddress!, chroma: table.baseAddress!)
        }
    }
}
