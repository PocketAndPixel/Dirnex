/// MPEG-4's half-sample prediction, opened to the package for MS-MPEG-4 v3's decoder in `VC1Video`,
/// whose P-pictures predict the same way (docs/MSMPEG4-VIDEO.md ▸ P-pictures ▸ Prediction).
package enum HalfSamplePrediction {
    // swiftlint:disable function_parameter_count
    /// An 8 × 8 block of `plane`, `width` × `height` samples with no padding, at `(x, y)` in half
    /// samples: between two samples `(a + b + rounding) >> 1`, between four `(a + b + c + d +
    /// rounding + 1) >> 2`. A block reaching past the edge repeats the edge samples.
    package static func predict(
        _ plane: UnsafePointer<UInt8>,
        width: Int,
        height: Int,
        x: Int,
        y: Int,
        rounding: Int,
        into target: UnsafeMutablePointer<UInt8>,
        stride: Int
    ) {
        // swiftlint:enable function_parameter_count
        PictureDecoder.predictBlock(
            plane,
            width: width,
            height: height,
            x: x,
            y: y,
            rounding: rounding,
            into: target,
            stride: stride
        )
    }

    /// A luma vector's chroma vector, in half samples: half the luma one, any fraction rounded to a
    /// half sample (H.263's rule).
    @inline(__always)
    package static func chromaVector(_ vector: Int) -> Int {
        PictureDecoder.chromaVector(vector)
    }
}
