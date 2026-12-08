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
// three planes cut to the layer's size, and no picture until a key picture has been decoded.

/// Decodes an MPEG-4 Part 2 video stream's intra and predicted pictures (Android's decoder,
/// NOTICE). B-pictures, and the tools `MPEG4Layer.unsupportedTool` names, are not decoded yet.
public final class MPEG4Decoder {
    public private(set) var layer: MPEG4Layer
    private var buffers: DecoderBuffers
    /// Which of the two frames holds the reference picture.
    private var referenceIndex = 0
    private var hasReference = false
    /// Macroblocks copied from the reference picture because their packet was damaged, over every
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
    /// or nil for a plane it does not decode, a damaged header, or a predicted plane before any
    /// key picture.
    public func decode(_ packet: [UInt8]) -> MPEG4Picture? {
        guard let start = planeStart(in: packet) else { return nil }
        return packet.withUnsafeBytes { raw -> MPEG4Picture? in
            var reader = BitReader(UnsafeRawBufferPointer(rebasing: raw[start...]))
            defer { reader.free() }
            guard let header = PlaneHeader(&reader, layer: layer) else { return nil }
            guard header.coded else { return hasReference ? picture(referenceIndex) : nil }
            switch header.kind {
            case .intra:
                break
            case .predicted:
                guard hasReference else { return nil }
            case .bidirectional, .sprite:
                return nil
            }
            let target = 1 - referenceIndex
            var decoder = PictureDecoder(
                buffers: buffers,
                current: buffers.frames[target],
                reference: buffers.frames[referenceIndex],
                header: header,
                layer: layer,
                reader: reader
            )
            decoder.decode()
            concealedMacroblocks += decoder.concealed
            referenceIndex = target
            hasReference = true
            return picture(target)
        }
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
            if code & 0xF0 == 0x20 {
                guard let layer = MPEG4Layer(configuration: Array(packet[index...])),
                      layer.unsupportedTool == nil
                else { return nil }
                if layer != self.layer {
                    if layer.width != self.layer.width || layer.height != self.layer.height {
                        buffers = DecoderBuffers(layer: layer)
                        hasReference = false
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
    /// Six dequantised DCs a macroblock (`predDC`).
    let dcStore: UnsafeMutablePointer<Int16>
    /// The first rows kept per macroblock column, and the first columns of the macroblock to the
    /// left: four blocks of eight each (`predDCAC_row`, `predDCAC_col`).
    let acRows: UnsafeMutablePointer<Int16>
    let acColumns: UnsafeMutablePointer<Int16>
    /// Six blocks of coefficients, the 16-wide prediction, and the transform's output.
    let blocks: UnsafeMutablePointer<Int16>
    let prediction: UnsafeMutablePointer<UInt8>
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
        frames = (0..<2).map { _ in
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
        dcStore = allocate(6 * total, Int16(1024))
        acRows = allocate(32 * columns, Int16(0))
        acColumns = allocate(32, Int16(0))
        blocks = allocate(6 * 64, Int16(0))
        prediction = allocate(384, UInt8(0))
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
