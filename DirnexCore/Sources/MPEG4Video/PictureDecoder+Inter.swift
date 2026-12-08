// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, combined_decode.cpp's GetMBData (its inter
// half) and vlc_dequant.cpp's VlcDequantH263InterBlock and VlcDequantMpegInterBlock
// (frameworks/av, media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: the two
// dequantisers are one function, and the block is transformed by the decoder's own IDCT.

extension PictureDecoder {
    /// Decodes a coded macroblock's vectors and blocks, or its intra blocks. False on a code error.
    mutating func decodeMacroblockData() -> Bool {
        let number = macroblock
        let mode = buffers.modes[number]
        if mode & Mode.intraMask != 0 {
            guard decodeIntraMacroblock() else { return false }
        } else {
            guard readVectors(mode: mode) else { return false }
            let codedBlocks = Int(buffers.codedBlocks[number])
            predictMacroblock(mode: mode, codedBlocks: codedBlocks)
            (buffers.dcStore + number &* 6).update(repeating: 1024, count: 6)
            for component in 0..<6 where (codedBlocks >> (5 &- component)) & 1 != 0 {
                guard decodeInterBlock(component) else { return false }
                let (target, stride) = destination(component)
                let offset = component < 4
                    ? (component >> 1) &* 128 &+ (component & 1) &* 8
                    : 256 &+ (component &- 4) &* 8
                let prediction = buffers.prediction + offset
                InverseTransform.add(
                    buffers.blocks + component &* 64, buffers.transform,
                    prediction: prediction, predictionStride: 16,
                    into: target, stride: stride
                )
            }
        }
        usePreviousQuantiser = true
        return true
    }

    /// Where a block of this macroblock lies in the picture, and that plane's stride.
    func destination(_ component: Int) -> (UnsafeMutablePointer<UInt8>, Int) {
        let left = column << 4
        let top = row << 4
        if component < 4 {
            let at = (top &+ (component >> 1) &* 8) &* width &+ left &+ (component & 1) &* 8
            return (current.luma + at, width)
        }
        let chromaWidth = width >> 1
        let at = (top >> 1) &* chromaWidth &+ (left >> 1)
        return ((component == 4 ? current.cb : current.cr) + at, chromaWidth)
    }

    /// Transforms the six intra blocks into the picture.
    mutating func writeIntraMacroblock() {
        for component in 0..<6 {
            let (target, stride) = destination(component)
            InverseTransform.put(
                buffers.blocks + component &* 64, buffers.transform, into: target, stride: stride
            )
        }
    }

    /// Decodes and dequantises one inter block. False on a code error.
    private mutating func decodeInterBlock(_ component: Int) -> Bool {
        let block = buffers.blocks + component &* 64
        block.update(repeating: 0, count: 64)
        let quantiser = Int(buffers.quantisers[macroblock])
        let mpeg = mpegQuantisation
        let matrix = buffers.interMatrix
        var index = 0
        var sum = 0
        while true {
            guard let event = readCoefficient(intra: false) else { return false }
            index &+= event.run
            guard index < 64 else { return false }
            let position = Int(MPEG4Tables.scans[index])
            let value: Int
            if mpeg {
                value = Self.mpegInter(
                    event.level,
                    Int(matrix[position]),
                    quantiser,
                    negative: event.negative
                )
                sum ^= value
            } else {
                value = Self.h263(
                    event.negative ? -event.level : event.level,
                    negative: event.negative,
                    quantiser
                )
            }
            block[position] = Int16(truncatingIfNeeded: value)
            index &+= 1
            if event.last { break }
        }
        if mpeg {
            Self.controlMismatch(block, sum: sum)
        }
        return true
    }

    /// MPEG's inter inverse quantisation, `(2|level| + 1) × W × QP / 16`, rounded toward zero.
    @inline(__always)
    static func mpegInter(_ value: Int, _ weight: Int, _ quantiser: Int, negative: Bool) -> Int {
        let product = (2 &* value &+ 1) &* weight &* quantiser
        return negative ? max((15 &- product) >> 4, -2048) : min(product >> 4, 2047)
    }

    /// MPEG's mismatch control: when the coefficients' sum is even, the last one moves by one
    /// toward odd. `sum` need only have the sum's lowest bit. True when it moved.
    @discardableResult @inline(__always)
    static func controlMismatch(_ block: UnsafeMutablePointer<Int16>, sum: Int) -> Bool {
        guard sum & 1 == 0 else { return false }
        block[63] ^= 1
        return true
    }
}
