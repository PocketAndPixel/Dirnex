// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, combined_decode.cpp's GetMBData (its intra
// half), vlc_dequant.cpp's VlcDequantH263IntraBlock and VlcDequantMpegIntraBlock, and
// cal_dc_scaler.cpp (frameworks/av, media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1),
// and changed: the two dequantisers are one function, the first row and column are stored for
// prediction the same way whichever direction predicted them, every stored value is clipped to
// 12 bits, the variable-complexity IDCT is replaced by the decoder's own, and a plane may take the
// alternate vertical scan (docs/MPEG4-VIDEO.md ▸ Interlacing ▸ The plane header).

extension PictureDecoder {
    /// Decodes an intra macroblock's six blocks and writes them into the picture.
    mutating func decodeIntraMacroblock() -> Bool {
        let number = macroblock
        let quantiser = Int(buffers.quantisers[number])
        var switched = false
        if header.intraDCThreshold != 0 {
            let running = usePreviousQuantiser ? Int(buffers.quantisers[number &- 1]) : quantiser
            switched = header.intraDCThreshold == 7 || running >= header.intraDCThreshold &* 2 &+ 11
        }
        dcScalerLuma = Self.dcScaler(quantiser, luma: true)
        dcScalerChroma = Self.dcScaler(quantiser, luma: false)
        for component in 0..<6 {
            let block = buffers.blocks + component &* 64
            block.update(repeating: 0, count: 64)
            if !switched {
                guard let difference = readIntraDC(component: component) else { return false }
                block[0] = Int16(truncatingIfNeeded: difference)
            }
            if decodeIntraBlock(component, switched: switched) < 0 {
                guard !switched else { return false }
                (block + 1).update(repeating: 0, count: 63)
            }
        }
        writeIntraMacroblock()
        return true
    }

    /// `cal_dc_scaler`.
    static func dcScaler(_ quantiser: Int, luma: Bool) -> Int {
        if quantiser < 5 { return 8 }
        if luma {
            if quantiser < 9 { return 2 &* quantiser }
            return quantiser < 25 ? quantiser &+ 8 : 2 &* quantiser &- 16
        }
        return quantiser < 25 ? (quantiser &+ 13) >> 1 : quantiser &- 6
    }

    /// Decodes and dequantises one intra block in place. Returns its coefficient count, or a
    /// negative number on a code error.
    private mutating func decodeIntraBlock(_ component: Int, switched: Bool) -> Int {
        let number = macroblock
        let block = buffers.blocks + component &* 64
        let quantiser = Int(buffers.quantisers[number])
        var acPrediction = buffers.acPrediction[number] != 0
        let direction = predictIntraBlock(component, block)
        // With the alternate vertical scan every block reads in it (docs/MPEG4-VIDEO.md ▸ Interlacing).
        let scan = header.alternateScan ? 64 : acPrediction ? (direction == 0 ? 64 : 128) : 0
        let mpeg = mpegQuantisation
        let matrix = buffers.intraMatrix
        var sum = 0
        var index = 1
        let coded = Int(buffers.codedBlocks[number]) & (1 << (5 &- component)) != 0
        if coded {
            index = switched ? 0 : 1
            while true {
                guard let event = readCoefficient(intra: true) else {
                    index = -1
                    acPrediction = false
                    break
                }
                index &+= event.run
                if index >= 64 {
                    index = -5
                    acPrediction = false
                    break
                }
                let position = Int(MPEG4Tables.scans[scan &+ index])
                let value = Int(block[position]) &+ (event.negative ? -event.level : event.level)
                if position >= 8, position & 7 != 0 {
                    let level = mpeg
                        ? Self.mpegIntra(value, Int(matrix[position]), quantiser)
                        : Self.h263(value, negative: event.negative, quantiser)
                    block[position] = Int16(truncatingIfNeeded: level)
                    sum ^= level
                } else {
                    block[position] = Int16(truncatingIfNeeded: value)
                }
                index &+= 1
                if event.last { break }
            }
        }
        if acPrediction { index = 64 }
        sum ^= storeAndDequantizeEdges(component, block, quantiser: quantiser)
        if block[0] != 0 {
            let dcValue = Self.clip12(
                Int(block[0]) &* (component < 4 ? dcScalerLuma : dcScalerChroma)
            )
            block[0] = Int16(dcValue)
            sum ^= dcValue
        }
        if mpeg, Self.controlMismatch(block, sum: sum), index >= 0 {
            index = 64
        }
        buffers.dcStore[number &* 6 &+ component] = block[0]
        return index
    }

    /// Keeps the first row and column, still quantised, for the blocks to the right and below,
    /// then dequantises them. Returns the parity the MPEG mismatch control needs.
    private func storeAndDequantizeEdges(
        _ component: Int,
        _ block: UnsafeMutablePointer<Int16>,
        quantiser: Int
    ) -> Int {
        let rowStore = buffers.acRows + (column &* 32 &+ Self.rowSlot(component) &* 8)
        let columnStore = buffers.acColumns + Self.columnSlot(component) &* 8
        let matrix = buffers.intraMatrix
        let mpeg = mpegQuantisation
        var sum = 0
        func dequantize(_ position: Int) {
            let value = Int(block[position])
            guard value != 0 else { return }
            let level = mpeg
                ? Self.mpegIntra(value, Int(matrix[position]), quantiser)
                : Self.h263(value, negative: value < 0, quantiser)
            block[position] = Int16(truncatingIfNeeded: level)
            sum ^= level
        }
        for offset in 1..<8 {
            rowStore[offset &- 1] = Int16(Self.clip12(Int(block[offset])))
            columnStore[offset &- 1] = Int16(Self.clip12(Int(block[offset &* 8])))
            dequantize(offset)
            dequantize(offset &* 8)
        }
        return sum
    }

    /// `B_Xtab` and `B_Ytab`: which of a macroblock's four stored rows and columns a block uses.
    @inline(__always)
    static func rowSlot(_ component: Int) -> Int {
        component < 4 ? component & 1 : component &- 2
    }

    @inline(__always)
    static func columnSlot(_ component: Int) -> Int {
        component < 4 ? component >> 1 : component &- 2
    }

    @inline(__always)
    static func clip12(_ value: Int) -> Int {
        min(max(value, -2048), 2047)
    }

    /// H.263's inverse quantisation of the signed level `value`: `QP × (2|level| + 1)`, less one
    /// when QP is even, with the level's sign.
    @inline(__always)
    static func h263(_ value: Int, negative: Bool, _ quantiser: Int) -> Int {
        let sign = negative ? -1 : 1
        return clip12(quantiser &* (2 &* value &+ sign) &- sign &+ (quantiser & 1) &* sign)
    }

    /// MPEG's intra inverse quantisation, `level × W × QP / 8`, rounded toward zero.
    @inline(__always)
    static func mpegIntra(_ value: Int, _ weight: Int, _ quantiser: Int) -> Int {
        let product = value &* weight &* quantiser
        return clip12((product &+ (7 & (product >> 63))) >> 3)
    }
}
