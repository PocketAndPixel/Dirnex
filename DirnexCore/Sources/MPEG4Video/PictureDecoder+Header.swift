// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, combined_decode.cpp's GetMBheader and
// vlc_decode.cpp's PV_VlcDecMCBPC_com_intra, PV_VlcDecMCBPC_com_inter, PV_VlcDecCBPY,
// PV_GetMBvectors, PV_DecodeMBVec, PV_DeScaleMVD, mv_prediction and PV_VlcDecMV (frameworks/av,
// media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: H.263's Annex J, K
// and T are left out, the two vector paths for f_code 1 and above are one, and an interlaced layer's
// `dct_type`, field vectors and what they leave are written from docs/MPEG4-VIDEO.md ▸ Interlacing.

extension PictureDecoder {
    /// Reads `not_coded`, MCBPC, `ac_pred_flag`, CBPY, DQUANT and `dct_type`. False on a code error.
    mutating func readMacroblockHeader(quantiser: inout Int) -> Bool {
        let number = macroblock
        let intraPlane = header.kind == .intra
        if !intraPlane, reader.readBit() {
            buffers.modes[number] = Mode.skipped
            let rows = buffers.acRows + column &* 32
            rows.update(repeating: 0, count: 32)
            buffers.acColumns.update(repeating: 0, count: 32)
            (buffers.dcStore + number &* 6).update(repeating: 1024, count: 6)
            return true
        }
        guard let mcbpc = intraPlane ? readIntraMCBPC() : readInterMCBPC() else { return false }
        let mode = Mode.fromType[mcbpc & 7]
        buffers.modes[number] = mode
        let intra = mode & Mode.intraMask != 0
        buffers.acPrediction[number] = intra && reader.readBit() ? 1 : 0
        guard var cbpy = readCBPY() else { return false }
        if !intra { cbpy = 15 - cbpy }
        buffers.codedBlocks[number] = UInt8((cbpy & 15) << 2 | (mcbpc >> 4) & 3)
        if mode & Mode.quantiserMask != 0 {
            // DQ_tab: 0 and 1 lower the quantiser by 1 and 2, 2 and 3 raise it by 1 and 2.
            let code = reader.read(2)
            let change = code < 2 ? -1 - code : code - 1
            quantiser = min(max(quantiser + change, 1), 31)
        }
        let blocksToTransform = intra || buffers.codedBlocks[number] != 0
        fieldTransform = interlaced && blocksToTransform && reader.readBit()
        return true
    }

    private mutating func readIntraMCBPC() -> Int? {
        var code = Int(reader.peek(9))
        guard code >= 8 else { return nil }
        code >>= 3
        if code >= 32 {
            reader.skip(1)
            return 3
        }
        let entry = MPEG4Tables.mcbpcIntra[code]
        reader.skip(Int(entry & 0xFF))
        return Int(entry >> 8)
    }

    private mutating func readInterMCBPC() -> Int? {
        let code = Int(reader.peek(9))
        guard code > 0 else { return nil }
        if code >= 256 {
            reader.skip(1)
            return 0
        }
        let entry = MPEG4Tables.mcbpcInter[code]
        reader.skip(Int(entry & 0xFF))
        return Int(entry >> 8)
    }

    private mutating func readCBPY() -> Int? {
        let code = Int(reader.peek(6))
        guard code >= 2 else { return nil }
        if code >= 48 {
            reader.skip(2)
            return 15
        }
        let entry = MPEG4Tables.cbpy[code]
        reader.skip(Int(entry & 0xFF))
        return Int(entry >> 8)
    }

    /// Reads the macroblock's one, four or two field vectors, and keeps in `vectorsX` and `vectorsY`
    /// what its neighbours predict from. Nil on a code error.
    mutating func readVectors(mode: UInt8) -> MacroblockMotion? {
        let code = header.forwardCode
        let vectorsPerRow = columns &* 2
        let base = (column &+ row &* vectorsPerRow) &* 2
        let fourVectors = mode == Mode.inter4V || mode == 0x15
        if interlaced, !fourVectors, reader.readBit() { return readFieldVectors() }
        var motion = MacroblockMotion(shape: fourVectors ? .quarters : .whole)
        for block in 0..<(fourVectors ? 4 : 1) {
            var (vectorX, vectorY) = predictVector(block)
            guard let differenceX = readVectorDifference(code),
                  let differenceY = readVectorDifference(code)
            else { return nil }
            vectorX = Self.wrap(vectorX, differenceX, code: code)
            vectorY = Self.wrap(vectorY, differenceY, code: code)
            motion.x[block] = vectorX
            motion.y[block] = vectorY
            let storeX = Int16(truncatingIfNeeded: vectorX)
            let storeY = Int16(truncatingIfNeeded: vectorY)
            for target in 0..<4 where fourVectors ? target == block : true {
                let offset = base &+ (target & 1) &+ (target >> 1) &* vectorsPerRow
                buffers.vectorsX[offset] = storeX
                buffers.vectorsY[offset] = storeY
            }
        }
        return motion
    }

    /// A field-predicted macroblock's reference fields and two vectors, coded against one
    /// prediction whose y is halved. It leaves its neighbours one vector, the fields' average, and
    /// a later B-plane its fields.
    private mutating func readFieldVectors() -> MacroblockMotion? {
        let code = header.forwardCode
        let topReference = reader.read(1)
        let bottomReference = reader.read(1)
        var motion = MacroblockMotion(
            shape: .fields,
            references: SIMD2(topReference, bottomReference)
        )
        let (predictedX, predictedY) = predictVector(0)
        for field in 0..<2 {
            guard let differenceX = readVectorDifference(code),
                  let differenceY = readVectorDifference(code)
            else { return nil }
            motion.x[field] = Self.wrap(predictedX, differenceX, code: code)
            motion.y[field] = Self.wrap(predictedY / 2, differenceY, code: code)
        }
        let number = macroblock
        buffers.fields[number] = UInt8(1 | topReference << 1 | bottomReference << 2)
        let kept = buffers.fieldVectors + number &* 4
        for field in 0..<2 {
            kept[field &* 2] = Int16(truncatingIfNeeded: motion.x[field])
            kept[field &* 2 &+ 1] = Int16(truncatingIfNeeded: motion.y[field])
        }
        let sumX = motion.x[0] &+ motion.x[1]
        let storeX = Int16(truncatingIfNeeded: (sumX >> 1) | (sumX & 1))
        let storeY = Int16(truncatingIfNeeded: motion.y[0] &+ motion.y[1])
        let vectorsPerRow = columns &* 2
        let base = (column &+ row &* vectorsPerRow) &* 2
        for target in 0..<4 {
            let offset = base &+ (target & 1) &+ (target >> 1) &* vectorsPerRow
            buffers.vectorsX[offset] = storeX
            buffers.vectorsY[offset] = storeY
        }
        return motion
    }

    /// One component's `motion_code` and `motion_residual`, as `PV_DeScaleMVD`'s difference.
    mutating func readVectorDifference(_ code: Int) -> Int? {
        guard let magnitude = readMotionCode() else { return nil }
        guard magnitude != 0, code > 1 else { return magnitude }
        let residual = reader.read(code &- 1)
        let difference = ((abs(magnitude) &- 1) << (code &- 1)) &+ residual &+ 1
        return magnitude < 0 ? -difference : difference
    }

    /// Adds the difference and wraps the vector into the range `f_code` allows.
    static func wrap(_ vector: Int, _ difference: Int, code: Int) -> Int {
        let halfRange = 1 << (code &+ 4)
        let mask = (halfRange << 1) &- 1
        return ((vector &+ difference &+ halfRange) & mask) &- halfRange
    }

    /// `PV_VlcDecMV`: the motion code, -32 to 32.
    private mutating func readMotionCode() -> Int? {
        var code = Int(reader.peek(13))
        if code >> 12 != 0 {
            reader.skip(1)
            return 0
        }
        let entry: Int32
        if code >= 512 {
            entry = MPEG4Tables.motionVector0[(code >> 8) &- 2]
        } else if code >= 128 {
            entry = MPEG4Tables.motionVector1[(code >> 2) &- 32]
        } else {
            guard code >= 4 else { return nil }
            code &-= 4
            entry = MPEG4Tables.motionVector2[code]
        }
        reader.skip(Int(entry & 0xFF) &+ 1)
        return Int(entry >> 8)
    }

    /// `mv_prediction`: the median of the left, above and above-right vectors that lie in the
    /// same video packet.
    private func predictVector(_ block: Int) -> (Int, Int) {
        let number = macroblock
        let slices = buffers.slices
        let vectorsPerRow = columns &* 2
        let vectorsX = buffers.vectorsX
        let vectorsY = buffers.vectorsY
        var leftX = 0, leftY = 0, aboveX = 0, aboveY = 0, rightX = 0, rightY = 0
        var found = 0
        var index = ((column << 1) &+ (block & 1)) &+ ((row << 1) &+ (block >> 1)) &* vectorsPerRow &- 1
        if block & 1 != 0 || (column > 0 && slices[number] == slices[number &- 1]) {
            leftX = Int(vectorsX[index])
            leftY = Int(vectorsY[index])
            found &+= 1
        }
        index = index &+ 1 &- vectorsPerRow
        if block >> 1 != 0 {
            index &-= block & 1
            aboveX = Int(vectorsX[index])
            aboveY = Int(vectorsY[index])
            rightX = Int(vectorsX[index &+ 1])
            rightY = Int(vectorsY[index &+ 1])
            found &+= 2
        } else if row > 0 {
            if slices[number] == slices[number &- columns] {
                aboveX = Int(vectorsX[index])
                aboveY = Int(vectorsY[index])
                found &+= 1
            }
            if column < columns &- 1, slices[number] == slices[number &- columns &+ 1] {
                index = index &+ 2 &- (block & 1)
                rightX = Int(vectorsX[index])
                rightY = Int(vectorsY[index])
                found &+= 1
            }
        }
        if found > 1 {
            return (Self.median(leftX, aboveX, rightX), Self.median(leftY, aboveY, rightY))
        }
        if found == 1 {
            return (leftX &+ aboveX &+ rightX, leftY &+ aboveY &+ rightY)
        }
        return (0, 0)
    }

    @inline(__always)
    private static func median(_ first: Int, _ second: Int, _ third: Int) -> Int {
        max(min(first, second), min(max(first, second), third))
    }
}
