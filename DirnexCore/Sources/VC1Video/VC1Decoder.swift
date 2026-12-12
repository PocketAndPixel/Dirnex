// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md); nothing here is FFmpeg's.

/// Decodes a WMV3 stream: VC-1's simple and main profiles (ST 421, docs/VC1-VIDEO.md), its I-, P-, B-
/// and BI-pictures (PLAN.md §M44 ▸ Slices 3 to 5), with overlap smoothing, range reduction, intensity
/// compensation and macroblock quantizers. The tools `VC1Sequence.unsupportedTool` names are not
/// decoded. Pictures come out in decode order, so a B-picture comes after the anchor it is shown
/// before: the caller puts them in order by presentation time.
public final class VC1Decoder {
    public let sequence: VC1Sequence
    private let buffers: VC1Buffers
    /// Which of frames 0 and 1 holds the latest anchor, an I- or P-picture, and whether there is one;
    /// and whether the other holds the anchor before it, which a B-picture predicts from as well. Frame
    /// 2 holds the latest B- or BI-picture.
    private var reference = 0
    private var hasReference = false
    private var hasOlder = false
    /// Whether each frame holds a range-reduced picture, shown scaled up (§8.1.1.4).
    private var reduced = [false, false, false]
    /// RND (§8.3.7): 1 after an I- or BI-picture, flipped by each P-picture, kept by a B-picture.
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

    /// Decodes one picture. Returns it, or nil for a P-picture with no anchor before it, a B-picture
    /// without two, or a damaged header. A picture of one byte or none is a skipped one (§7.1.1.4),
    /// which repeats the latest anchor.
    public func decode(_ packet: [UInt8]) -> VC1Picture? {
        guard packet.count > 1 else { return hasReference ? picture(reference) : nil }
        return packet.withUnsafeBytes { raw -> VC1Picture? in
            var reader = VC1BitReader(raw)
            defer { reader.free() }
            // The type sets RND whether or not the rest of the header reads.
            switch VC1PictureHeader.kind(of: reader, sequence: sequence) {
            case .intra, .bidirectionalIntra: rounding = 1
            case .predicted: rounding ^= 1
            case .bidirectional, nil: break
            }
            guard let header = VC1PictureHeader(&reader, sequence: sequence, buffers: buffers) else { return nil }
            switch header.kind {
            case .intra:
                let target = hasReference ? 1 - reference : reference
                decodeIntra(header, &reader, into: target)
                // Direct mode in the B-pictures before it takes 0 for every macroblock (§8.4.5.4).
                buffers.direct.initialize(repeating: 0, count: 2 * buffers.columns * buffers.rows)
                hasOlder = hasReference
                return anchor(target, header)
            case .predicted:
                guard hasReference, let inter = header.inter else { return nil }
                prepareReference(header, inter)
                let target = 1 - reference
                decodePredicted(header, inter, &reader, into: target)
                hasOlder = true
                return anchor(target, header)
            case .bidirectionalIntra:
                decodeIntra(header, &reader, into: 2)
                reduced[2] = header.rangeReduced
                return picture(2)
            case .bidirectional:
                guard hasOlder, let inter = header.inter else { return nil }
                decodeBidirectional(header, inter, &reader)
                reduced[2] = header.rangeReduced
                return picture(2)
            }
        }
    }

    /// Forgets the anchors, as after a seek.
    public func reset() {
        hasReference = false
        hasOlder = false
    }

    /// Makes frame `target` the latest anchor, and returns its picture.
    private func anchor(_ target: Int, _ header: VC1PictureHeader) -> VC1Picture {
        reduced[target] = header.rangeReduced
        reference = target
        hasReference = true
        return picture(target)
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

    private func decodePredicted(
        _ header: VC1PictureHeader,
        _ inter: VC1InterHeader,
        _ reader: inout VC1BitReader,
        into target: Int
    ) {
        let overlapped = overlaps(header)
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
    }

    /// A B-picture into frame 2, from the anchor before the latest, scaled to its range first when the
    /// two differ (§8.4.4.14), and the latest. No overlap smoothing, and an I-picture's loop filter
    /// (§8.6.3).
    private func decodeBidirectional(
        _ header: VC1PictureHeader,
        _ inter: VC1InterHeader,
        _ reader: inout VC1BitReader
    ) {
        let older = 1 - reference
        if header.rangeReduced != reduced[older] {
            buffers.frames[older].scaleRange(buffers, down: header.rangeReduced)
            reduced[older] = header.rangeReduced
        }
        let forward = VC1PredictedPicture(
            buffers: buffers, frame: buffers.frames[2], reference: buffers.frames[older],
            header: header, inter: inter, rounding: rounding, fastChroma: sequence.fastChromaMotion
        )
        var picture = VC1BidirectionalPicture(
            picture: forward,
            backward: buffers.frames[reference],
            fraction: header.fraction
        )
        if !picture.decode(&reader) { damagedPictures += 1 }
        if sequence.loopFilter { buffers.frames[2].filterIntra(buffers, quantizer: header.quantizer) }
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
