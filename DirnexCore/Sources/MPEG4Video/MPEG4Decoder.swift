// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, pvdec_api.cpp's PVAllocVideoData,
// PVDecodeVopHeader and PVDecodeVopBody (frameworks/av, media/module/codecs/m4v_h263/dec, tag
// android-16.0.0_r1), and changed: one layer, no scalability or H.263, a picture handed back as
// three planes cut to the layer's size, and no picture until a key picture has been decoded. The
// B-pictures, the clock and the group header's time code are not Android's: they are written from
// docs/MPEG4-VIDEO.md ▸ B-pictures, which describes FFmpeg's decoder in our own words.

/// Decodes an MPEG-4 Part 2 video stream's intra, predicted and bidirectional pictures (Android's
/// decoder, NOTICE, and docs/MPEG4-VIDEO.md). The tools `MPEG4Layer.unsupportedTool` names are not
/// decoded.
public final class MPEG4Decoder {
    public private(set) var layer: MPEG4Layer
    private var buffers: DecoderBuffers
    /// Which frames hold the past and the future reference, and which one a B-picture is decoded
    /// into: always the three frames in some order.
    private var past = 0
    private var future = 1
    private var spare = 2
    /// How many references have been decoded since the start, the last size change or `reset()`,
    /// up to two.
    private var references = 0
    private var clock = PlaneClock()
    /// Macroblocks copied from a reference picture because their packet was damaged, over every
    /// picture this decoder has made.
    public private(set) var concealedMacroblocks = 0

    /// A decoder for the layer in `configuration`, or nil when there is none or it uses a tool
    /// this decoder cannot read.
    public init?(configuration: [UInt8]) {
        guard let layer = MPEG4Layer(configuration: configuration), layer.unsupportedTool == nil
        else { return nil }
        self.layer = layer
        buffers = DecoderBuffers(layer: layer)
    }

    /// True when the configuration's layer uses only tools this decoder reads.
    public static func supports(configuration: [UInt8]) -> Bool {
        MPEG4Layer(configuration: configuration)?.unsupportedTool == nil
    }

    /// Decodes one packet: a plane, perhaps after layer and group headers. Returns the picture,
    /// or nil for a plane it does not decode, a damaged header, a predicted plane before any key
    /// picture, or a B-plane without two references.
    ///
    /// Pictures come back in the file's order, a B-picture after the reference shown after it.
    public func decode(_ packet: [UInt8]) -> MPEG4Picture? {
        guard let start = planeStart(in: packet) else { return nil }
        return packet.withUnsafeBytes { raw -> MPEG4Picture? in
            var reader = BitReader(UnsafeRawBufferPointer(rebasing: raw[start...]))
            defer { reader.free() }
            guard let header = PlaneHeader(&reader, layer: layer) else { return nil }
            let timing = clock.advance(
                to: header,
                resolution: layer.timeIncrementResolution,
                interlaced: layer.interlaced
            )
            let bidirectional = header.kind == .bidirectional
            guard header.coded else {
                if bidirectional { return references == 2 ? picture(past) : nil }
                return references > 0 ? picture(future) : nil
            }
            switch header.kind {
            case .intra:
                break
            case .predicted:
                guard references > 0 else { return nil }
            case .bidirectional:
                guard references == 2, let timing else { return nil }
                decode(header, reader, into: spare, timing: timing)
                return picture(spare)
            case .sprite:
                return nil
            }
            let target = past
            decode(header, reader, into: target, timing: .none)
            past = future
            future = target
            references = min(references + 1, 2)
            return picture(target)
        }
    }

    /// Forgets the reference pictures, as after a seek: B-planes give nil until two more are decoded.
    public func reset() {
        references = 0
    }

    /// Decodes a plane into frame `target`, predicting from the past and future references.
    private func decode(
        _ header: PlaneHeader,
        _ reader: BitReader,
        into target: Int,
        timing: DirectTiming
    ) {
        let bidirectional = header.kind == .bidirectional
        var decoder = PictureDecoder(
            buffers: buffers,
            current: buffers.frames[target],
            reference: buffers.frames[bidirectional ? past : future],
            future: buffers.frames[future],
            header: header,
            layer: layer,
            reader: reader,
            timing: timing
        )
        decoder.decode()
        concealedMacroblocks += decoder.concealed
    }

    /// The offset of the plane's start code. A layer header before it replaces the decoder's
    /// layer, and nil when the new one is unsupported.
    private func planeStart(in packet: [UInt8]) -> Int? {
        var index = 0
        while index + 3 < packet.count {
            guard packet[index] == 0, packet[index + 1] == 0, packet[index + 2] == 1 else {
                index += 1
                continue
            }
            let code = packet[index + 3]
            if code == 0xB6 { return index }
            if code == 0xB3 { readGroupTime(packet, at: index + 4) }
            if code & 0xF0 == 0x20 {
                clock.readLayer()
                guard let layer = MPEG4Layer(configuration: Array(packet[index...])),
                      layer.unsupportedTool == nil
                else { return nil }
                if layer != self.layer {
                    if layer.width != self.layer.width || layer.height != self.layer.height {
                        buffers = DecoderBuffers(layer: layer)
                        references = 0
                    } else {
                        buffers.load(layer)
                    }
                    self.layer = layer
                }
            }
            index += 4
        }
        return nil
    }

    /// A group-of-planes header's time code (hours, minutes, a marker, seconds), which sets the
    /// clock's base. One whose first 23 bits are all zero, which its marker bit rules out, is
    /// taken as damaged and left alone, as FFmpeg leaves it.
    private func readGroupTime(_ packet: [UInt8], at index: Int) {
        guard index + 3 <= packet.count else { return }
        let bits = Int(packet[index]) << 16 | Int(packet[index + 1]) << 8 | Int(packet[index + 2])
        guard bits >> 1 != 0 else { return }
        clock.startGroup(hours: bits >> 19, minutes: (bits >> 13) & 63, seconds: (bits >> 6) & 63)
    }

    /// A frame cut to the layer's size.
    private func picture(_ index: Int) -> MPEG4Picture {
        let frame = buffers.frames[index]
        let width = layer.width, height = layer.height
        let chromaWidth = (width + 1) / 2, chromaHeight = (height + 1) / 2
        func cut(
            _ plane: UnsafeMutablePointer<UInt8>,
            _ stride: Int,
            _ columns: Int,
            _ rows: Int
        ) -> [UInt8] {
            [UInt8](unsafeUninitializedCapacity: columns * rows) { out, count in
                for row in 0..<rows {
                    let line = plane + row * stride
                    (out.baseAddress! + row * columns).update(from: line, count: columns)
                }
                count = columns * rows
            }
        }
        return MPEG4Picture(
            width: width,
            height: height,
            luma: cut(frame.luma, buffers.width, width, height),
            cb: cut(frame.cb, buffers.width / 2, chromaWidth, chromaHeight),
            cr: cut(frame.cr, buffers.width / 2, chromaWidth, chromaHeight)
        )
    }
}

/// A decoded picture in 4:2:0: a full-size luma plane and two chroma planes of half the width and
/// height, rounded up, each packed with no padding.
public struct MPEG4Picture: Sendable, Equatable {
    public let width: Int
    public let height: Int
    public let luma: [UInt8]
    public let cb: [UInt8]
    public let cr: [UInt8]
}

/// One picture's three planes, in whole macroblocks.
struct Frame {
    let luma: UnsafeMutablePointer<UInt8>
    let cb: UnsafeMutablePointer<UInt8>
    let cr: UnsafeMutablePointer<UInt8>
}

/// The decoder's memory for one layer size, allocated once (`PVAllocVideoData`).
final class DecoderBuffers {
    let width: Int
    let height: Int
    let columns: Int
    let total: Int
    let frames: [Frame]
    /// Per macroblock: `Mode`, `CBP`, `QPMB`, the video packet, `acPredFlag`.
    let modes: UnsafeMutablePointer<UInt8>
    let codedBlocks: UnsafeMutablePointer<UInt8>
    let quantisers: UnsafeMutablePointer<Int16>
    let slices: UnsafeMutablePointer<Int32>
    let acPrediction: UnsafeMutablePointer<UInt8>
    /// Four vectors a macroblock, two to a row (`motX`, `motY`).
    let vectorsX: UnsafeMutablePointer<Int16>
    let vectorsY: UnsafeMutablePointer<Int16>
    /// Per macroblock of the latest I- or P-plane, for field direct mode: 0, or 1 for a
    /// field-predicted one with its top and bottom fields' reference fields in bits 1 and 2; and
    /// its two field vectors, top x and y, then bottom x and y.
    let fields: UnsafeMutablePointer<UInt8>
    let fieldVectors: UnsafeMutablePointer<Int16>
    /// Six dequantised DCs a macroblock (`predDC`).
    let dcStore: UnsafeMutablePointer<Int16>
    /// The first rows kept per macroblock column, and the first columns of the macroblock to the
    /// left: four blocks of eight each (`predDCAC_row`, `predDCAC_col`).
    let acRows: UnsafeMutablePointer<Int16>
    let acColumns: UnsafeMutablePointer<Int16>
    /// Six blocks of coefficients, the 16-wide prediction, and the transform's output.
    let blocks: UnsafeMutablePointer<Int16>
    let prediction: UnsafeMutablePointer<UInt8>
    /// A B-macroblock's backward prediction, laid out as `prediction`, and its vectors: four x and
    /// four y forward, then four x and four y backward.
    let backwardPrediction: UnsafeMutablePointer<UInt8>
    let bidirectionalVectors: UnsafeMutablePointer<Int>
    let transform: UnsafeMutablePointer<Int32>
    let intraMatrix: UnsafeMutablePointer<Int32>
    let interMatrix: UnsafeMutablePointer<Int32>
    private let allocations: [UnsafeMutableRawPointer]

    init(layer: MPEG4Layer) {
        columns = layer.macroblockColumns
        total = columns * layer.macroblockRows
        width = columns * 16
        height = layer.macroblockRows * 16
        var allocations: [UnsafeMutableRawPointer] = []
        func allocate<T>(_ count: Int, _ value: T) -> UnsafeMutablePointer<T> {
            let pointer = UnsafeMutablePointer<T>.allocate(capacity: count)
            pointer.initialize(repeating: value, count: count)
            allocations.append(UnsafeMutableRawPointer(pointer))
            return pointer
        }
        let lumaSize = width * height
        frames = (0..<3).map { _ in
            Frame(
                luma: allocate(lumaSize, UInt8(128)),
                cb: allocate(lumaSize / 4, UInt8(128)),
                cr: allocate(lumaSize / 4, UInt8(128))
            )
        }
        modes = allocate(total, Mode.intra)
        codedBlocks = allocate(total, UInt8(0))
        quantisers = allocate(total, Int16(0))
        slices = allocate(total, Int32(0))
        acPrediction = allocate(total, UInt8(0))
        vectorsX = allocate(4 * total, Int16(0))
        vectorsY = allocate(4 * total, Int16(0))
        fields = allocate(total, UInt8(0))
        fieldVectors = allocate(4 * total, Int16(0))
        dcStore = allocate(6 * total, Int16(1024))
        acRows = allocate(32 * columns, Int16(0))
        acColumns = allocate(32, Int16(0))
        blocks = allocate(6 * 64, Int16(0))
        prediction = allocate(384, UInt8(0))
        backwardPrediction = allocate(384, UInt8(0))
        bidirectionalVectors = allocate(16, 0)
        transform = allocate(64, Int32(0))
        intraMatrix = allocate(64, Int32(0))
        interMatrix = allocate(64, Int32(0))
        self.allocations = allocations
        load(layer)
    }

    /// Copies the layer's matrices.
    func load(_ layer: MPEG4Layer) {
        for index in 0..<64 {
            intraMatrix[index] = layer.intraMatrix[index]
            interMatrix[index] = layer.interMatrix[index]
        }
    }

    deinit {
        for allocation in allocations {
            allocation.deallocate()
        }
    }
}
