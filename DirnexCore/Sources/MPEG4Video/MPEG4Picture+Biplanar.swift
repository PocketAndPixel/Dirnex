// Dirnex's own, not ported: Android's decoder hands its planes to the codec framework as they are.

extension MPEG4Picture {
    /// Writes the picture into a two-plane 4:2:0 buffer laid out as Core Video's `420v` is (PLAN.md
    /// §M43 ▸ Slice 4): each luma row into `luma`, `lumaRowBytes` apart, and each chroma row into
    /// `chroma`, `chromaRowBytes` apart, as Cb and Cr pairs. Bytes past a row's end are left alone.
    ///
    /// Here rather than in the app, so that a Debug build copies a DVD-sized picture as fast as a
    /// release one: this target is built `-O` in every configuration (PLAN.md §M43 ▸ P0).
    public func writeBiplanar(
        luma: UnsafeMutableRawPointer,
        lumaRowBytes: Int,
        chroma: UnsafeMutableRawPointer,
        chromaRowBytes: Int
    ) {
        self.luma.withUnsafeBufferPointer { source in
            guard let base = source.baseAddress else { return }
            for row in 0..<height {
                (luma + row * lumaRowBytes).copyMemory(from: base + row * width, byteCount: width)
            }
        }
        let chromaWidth = (width + 1) / 2
        let chromaHeight = (height + 1) / 2
        cb.withUnsafeBufferPointer { cbSource in
            cr.withUnsafeBufferPointer { crSource in
                guard let cbBase = cbSource.baseAddress, let crBase = crSource.baseAddress else { return }
                for row in 0..<chromaHeight {
                    let target = (chroma + row * chromaRowBytes).assumingMemoryBound(to: UInt8.self)
                    let cbRow = cbBase + row * chromaWidth
                    let crRow = crBase + row * chromaWidth
                    for column in 0..<chromaWidth {
                        target[2 * column] = cbRow[column]
                        target[2 * column + 1] = crRow[column]
                    }
                }
            }
        }
    }
}
