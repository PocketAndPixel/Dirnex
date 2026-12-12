// Written from SMPTE ST 421:2013 (docs/VC1-VIDEO.md ▸ P-pictures and ▸ Macroblock quantizers); nothing
// here is FFmpeg's.

extension VC1PredictedPicture {
    init(
        buffers: VC1Buffers,
        frame: VC1Frame,
        reference: VC1Frame,
        header: VC1PictureHeader,
        inter: VC1InterHeader,
        rounding: Int32,
        fastChroma: Bool,
        overlapped: Bool = false
    ) {
        self.buffers = buffers
        self.frame = frame
        self.inter = inter
        self.rounding = rounding
        self.fastChroma = fastChroma
        self.overlapped = overlapped
        let quantizer = header.quantizer
        self.quantizer = quantizer
        halfStep = header.halfStep ? 1 : 0
        uniform = header.uniform
        macroblockQuantizer = inter.macroblockQuantizer
        intraSet = VC1Codes.set(
            index: header.chromaCodingSet,
            intra: true,
            quantizerIndex: header.quantizerIndex
        )
        interSet = VC1Codes.set(
            index: header.chromaCodingSet,
            intra: false,
            quantizerIndex: header.quantizerIndex
        )
        blocks = VC1BlockReader(
            quantizer: quantizer,
            highMotionDC: header.highMotionDC,
            quantizerVaries: inter.macroblockQuantizer.varies
        )
        dcStep = Int32(VC1IntraPicture.dcStep(quantizer))
        dequantizer = VC1Dequantizer(
            scale: Int32(2 * quantizer) + halfStep,
            offset: header.uniform ? 0 : Int32(quantizer)
        )
        vectorCode = VC1Codes.motionVector[inter.vectorCode]
        patternCode = VC1Codes.interPattern[inter.patternCode]
        rate = VC1Codes.rate(quantizer: quantizer)
        let width = buffers.lumaStride, height = buffers.lumaRows
        lumaPlane = .init(samples: reference.luma, stride: width, width: width, height: height)
        cbPlane = .init(
            samples: reference.cb,
            stride: width / 2,
            width: width / 2,
            height: height / 2
        )
        crPlane = .init(
            samples: reference.cr,
            stride: width / 2,
            width: width / 2,
            height: height / 2
        )
    }

    /// The macroblock's quantizer from VOPDQUANT, reading MQDIFF and ABSMQ when the picture has them
    /// (§7.1.3.4). False for an MQUANT outside 1 to 31. A picture without VOPDQUANT keeps PQUANT.
    mutating func readQuantizer(_ reader: inout VC1BitReader, _ place: VC1MacroblockPlace) -> Bool {
        guard macroblockQuantizer.varies else { return true }
        guard let step = macroblockQuantizer.macroblock(
            &reader,
            quantizer: quantizer,
            at: place,
            rows: buffers.rows
        ) else { return false }
        quantize(at: step)
        return true
    }

    /// Takes `step` for the macroblock's blocks (§8.1.3.8): its DCStepSize and DC differential, and an
    /// AC step of twice MQUANT, plus HALFQP only when MQUANT is PQUANT as coded rather than derived from
    /// VOPDQUANT, and MQUANT more away from 0 under the non-uniform quantizer.
    private mutating func quantize(at step: VC1Step) {
        let value = step.quantizer
        blocks.quantizer = value
        dcStep = Int32(VC1IntraPicture.dcStep(value))
        dequantizer = VC1Dequantizer(
            scale: Int32(2 * value) + (step.derived ? 0 : halfStep),
            offset: uniform ? 0 : Int32(value)
        )
    }
}
