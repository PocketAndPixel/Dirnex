// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, combined_decode.cpp's DecodeFrameCombinedMode,
// packet_util.cpp's PV_ReadVideoPacketHeader, bitstream.cpp's quickSearchVideoPacketHeader and
// conceal.cpp's ConcealPacket (frameworks/av, media/module/codecs/m4v_h263/dec, tag
// android-16.0.0_r1), and changed: the picture's state is a value the decoder makes per picture,
// H.263's short header and data partitioning are left out, and after a damaged packet the
// concealment starts at the first macroblock not decoded rather than one before it. B-planes, which
// Android's decoder does not decode, follow docs/MPEG4-VIDEO.md ▸ B-pictures ▸ Video packets.

/// Decodes one plane into `current`. An intra plane predicts from nothing, a predicted one from
/// `reference`, and a B-plane from `reference` forward and `future` backward.
///
/// It holds the decoder's buffers as pointers, so a picture's loops run with no reference
/// counting and no exclusivity checks.
struct PictureDecoder {
    let buffers: DecoderBuffers
    let current: Frame
    let reference: Frame
    let future: Frame
    let header: PlaneHeader
    let timing: DirectTiming
    let mpegQuantisation: Bool
    /// The layer's `quarter_sample` and `interlaced` (docs/MPEG4-VIDEO.md ▸ Quarter-pel and
    /// ▸ Interlacing).
    let quarterPel: Bool
    let interlaced: Bool
    let quantPrecision: Int
    let timeIncrementBits: Int
    /// The luma plane's width and height in samples, whole macroblocks.
    let width: Int
    let height: Int
    let columns: Int
    let total: Int
    let macroblockIDBits: Int

    var reader: BitReader
    /// `mbnum`, `mbnum_row` and `mbnum_col`.
    var macroblock = 0
    var row = 0
    var column = 0
    var usePreviousQuantiser = false
    var dcScalerLuma = 8
    var dcScalerChroma = 8
    /// The quantiser a packet header last set (`currVop->quantizer`).
    var planeQuantiser: Int
    /// The macroblock's `dct_type`: its luma blocks are fields.
    var fieldTransform = false
    /// A B-plane's predictions for its next forward and backward vectors.
    var forwardPredictions = VectorPredictions()
    var backwardPredictions = VectorPredictions()
    /// How many macroblocks were copied from the reference because their packet was damaged.
    private(set) var concealed = 0

    init(
        buffers: DecoderBuffers,
        current: Frame,
        reference: Frame,
        future: Frame,
        header: PlaneHeader,
        layer: MPEG4Layer,
        reader: BitReader,
        timing: DirectTiming
    ) {
        self.buffers = buffers
        self.current = current
        self.reference = reference
        self.future = future
        self.header = header
        self.timing = timing
        mpegQuantisation = layer.mpegQuantisation
        quarterPel = layer.quarterPel
        interlaced = layer.interlaced
        quantPrecision = layer.quantPrecision
        timeIncrementBits = layer.timeIncrementBits
        width = buffers.width
        height = buffers.height
        columns = buffers.columns
        total = buffers.total
        macroblockIDBits = MPEG4Layer.bitCount(buffers.total - 1)
        self.reader = reader
        planeQuantiser = header.quantiser
    }

    /// Decodes every macroblock, concealing any packet that fails.
    ///
    /// An intra or predicted plane leaves its macroblocks' modes and vectors in the buffers, where a
    /// B-plane after it reads them, and a B-plane changes neither.
    mutating func decode() {
        let bidirectional = header.kind == .bidirectional
        let markerLength: Int
        let stuffingLength: Int
        switch header.kind {
        case .intra:
            markerLength = 17
            stuffingLength = 9
        case .bidirectional:
            markerLength = 16 + max(header.forwardCode, header.backwardCode, 2)
            stuffingLength = 0
        case .predicted, .sprite:
            markerLength = 16 + header.forwardCode
            stuffingLength = 10
        }
        if !bidirectional {
            buffers.vectorsX.update(repeating: 0, count: 4 * total)
            buffers.vectorsY.update(repeating: 0, count: 4 * total)
            buffers.fields.update(repeating: 0, count: total)
        }
        var next = 0
        var slice: Int32 = 0
        var quantiser = header.quantiser
        while true {
            let packetStart = reader.position
            var expected = decodePacket(
                from: next, slice: slice, quantiser: &quantiser,
                markerLength: markerLength, stuffingLength: stuffingLength
            )
            if expected >= total { return }
            let failed = expected < 0
            if failed {
                expected = -expected - 1
                reader.position = packetStart & ~7
            }
            next = nextPacket(markerLength: markerLength) ?? total
            // A B-plane's packet can end before macroblocks that take no bits.
            if bidirectional, !failed { expected = skipColocated(from: expected, to: next) }
            if next > expected { conceal(expected..<next, slice: slice) }
            quantiser = planeQuantiser
            slice &+= 1
            if next >= total { return }
        }
    }

    /// Decodes macroblocks from `start` until the packet ends. Returns the first macroblock not
    /// decoded, `total` when the plane is done, or `-(start + 1)` when the packet failed.
    private mutating func decodePacket(
        from start: Int,
        slice: Int32,
        quantiser: inout Int,
        markerLength: Int,
        stuffingLength: Int
    ) -> Int {
        var number = start
        usePreviousQuantiser = false
        forwardPredictions = VectorPredictions()
        backwardPredictions = VectorPredictions()
        let bidirectional = header.kind == .bidirectional
        skipMacroblockStuffing(stuffingLength)
        while true {
            moveTo(number)
            buffers.slices[number] = slice
            if bidirectional {
                guard decodeBidirectionalMacroblock(quantiser: &quantiser) else { return -(start + 1) }
            } else {
                guard readMacroblockHeader(quantiser: &quantiser) else { return -(start + 1) }
                buffers.quantisers[number] = Int16(quantiser)
                if buffers.modes[number] != Mode.skipped {
                    guard decodeMacroblockData() else { return -(start + 1) }
                } else {
                    copySkippedMacroblock()
                }
            }
            number += 1
            skipMacroblockStuffing(stuffingLength)
            if number >= total {
                if !reader.hasValidStuffing { conceal(start..<total, slice: slice) }
                reader.skipStuffing()
                return total
            }
            let ahead = reader.peekAfterStuffing(23)
            if ahead >> UInt32(23 - markerLength) == 1 || ahead == 0, reader.hasValidStuffing {
                return number
            }
        }
    }

    mutating func moveTo(_ number: Int) {
        macroblock = number
        row = number / columns
        column = number - row * columns
    }

    /// Skips `0000 0000 1` (or `0000 0000 01` after a predicted plane's `not_coded` bit). A
    /// B-plane has none, and passes 0.
    private mutating func skipMacroblockStuffing(_ length: Int) {
        guard length > 0 else { return }
        while reader.peek(length) == 1 {
            reader.skip(length)
        }
    }

    /// The next video packet's first macroblock, searching byte by byte past damage. Nil at the
    /// end of the plane.
    private mutating func nextPacket(markerLength: Int) -> Int? {
        while true {
            if let first = readPacketHeader(markerLength: markerLength) { return first }
            reader.skipStuffing()
            guard !reader.atEnd else { return nil }
            if reader.peek(32) & 0xFFFF_FFF0 == 0x1B0 { return nil }
            while true {
                guard !reader.atEnd else { return nil }
                if reader.peekAfterStuffing(markerLength) == 1 { break }
                reader.skip(8)
            }
        }
    }

    /// Reads a video packet header at the next byte boundary (`PV_ReadVideoPacketHeader`).
    private mutating func readPacketHeader(markerLength: Int) -> Int? {
        guard reader.peekAfterStuffing(markerLength) == 1 else { return nil }
        reader.skipStuffing()
        reader.skip(markerLength)
        var first = reader.read(macroblockIDBits)
        if first >= total {
            first = min(macroblock + 1, total - 1)
        }
        let quantiser = reader.read(quantPrecision)
        guard quantiser > 0 else { return nil }
        planeQuantiser = quantiser
        if reader.readBit() {
            // header_extension_code: the time, the coding type, intra_dc_vlc_thr and the codes.
            while reader.readBit(), !reader.atEnd {}
            reader.skip(1 + timeIncrementBits + 1 + 2 + 3)
            if header.kind != .intra { reader.skip(3) }
            if header.kind == .bidirectional { reader.skip(3) }
        }
        return first
    }

    /// Copies the macroblocks from the reference picture and marks them skipped. A B-plane copies
    /// from its past reference and leaves the future reference's modes alone.
    private mutating func conceal(_ range: Range<Int>, slice: Int32) {
        concealed += range.count
        let bidirectional = header.kind == .bidirectional
        for number in range {
            moveTo(number)
            copySkippedMacroblock()
            buffers.slices[number] = slice
            if !bidirectional { buffers.modes[number] = Mode.skipped }
        }
    }
}

/// A B-plane's predictions for one direction's next vectors, one a field: the last vector decoded,
/// which a frame vector sets for both fields (docs/MPEG4-VIDEO.md ▸ B-pictures ▸ The macroblock and
/// ▸ Interlacing ▸ The macroblock in a B-plane).
struct VectorPredictions {
    var x = SIMD2<Int>()
    var y = SIMD2<Int>()
}

/// `MODE_…` in `mp4def.h`: a macroblock's coding, as bits.
enum Mode {
    static let intra: UInt8 = 0x08
    static let intraQ: UInt8 = 0x09
    static let skipped: UInt8 = 0x10
    static let inter4V: UInt8 = 0x14
    static let inter: UInt8 = 0x16
    static let interQ: UInt8 = 0x17
    static let intraMask: UInt8 = 0x08
    static let oneVectorMask: UInt8 = 0x02
    static let quantiserMask: UInt8 = 0x01
    /// `MBtype_mode`: the mode for the low three bits of MCBPC.
    static let fromType: [UInt8] = [inter, interQ, inter4V, intra, intraQ, 0x15, skipped, skipped]
}
