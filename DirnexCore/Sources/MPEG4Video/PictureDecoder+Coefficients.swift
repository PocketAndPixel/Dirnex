// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, vlc_decode.cpp's VlcDecTCOEFIntra,
// VlcDecTCOEFInter and PV_VlcDecIntraDCPredSize, and dec_pred_intra_dc.cpp's
// PV_DecodePredictedIntraDC (frameworks/av, media/module/codecs/m4v_h263/dec, tag
// android-16.0.0_r1), and changed: the intra and inter decoders are one function over their two
// sets of tables, and the DC size's chain of tests is two loops.

/// One `(last, run, level)` event and its sign (`Tcoef`).
struct Coefficient {
    var run: Int
    var level: Int
    var last: Bool
    var negative: Bool
}

extension PictureDecoder {
    /// The next event in an intra or inter block, with all three escape modes. Nil on a code
    /// error.
    @inline(__always)
    mutating func readCoefficient(intra: Bool) -> Coefficient? {
        guard var event = readEvent(intra: intra) else { return nil }
        let escape = intra ? event.level == 0xFF : event.run == 0xBF
        guard escape else { return event }
        if !event.negative {
            // Escape mode 1: the level is past the largest a code carries for its run.
            guard var offset = readEvent(intra: intra) else { return nil }
            let longest = offset.last ? (intra ? 20 : 40) : (intra ? 14 : 26)
            guard offset.run <= longest else { return nil }
            let table = intra ? MPEG4Tables.intraMaxLevel : MPEG4Tables.interMaxLevel
            offset.level &+= Int(table[(offset.last ? 64 : 0) &+ offset.run])
            return offset
        }
        if !reader.readBit() {
            // Escape mode 2: the run is past the longest a code carries for its level.
            guard var offset = readEvent(intra: intra) else { return nil }
            let largest = offset.last ? (intra ? 8 : 3) : (intra ? 27 : 12)
            guard offset.level <= largest else { return nil }
            let table = offset.last
                ? (intra ? MPEG4Tables.intraMaxRun1 : MPEG4Tables.interMaxRun1)
                : (intra ? MPEG4Tables.intraMaxRun0 : MPEG4Tables.interMaxRun0)
            offset.run &+= Int(table[offset.level]) &+ 1
            return offset
        }
        // Escape mode 3: last, a 6-bit run, a marker, a 12-bit level and a marker.
        let head = reader.read(8)
        event.last = head >> 7 != 0
        event.run = (head >> 1) & 0x3F
        let level = reader.read(13) >> 1
        event.negative = level >= 2048
        event.level = event.negative ? 4096 &- level : level
        return event
    }

    /// One code from the coefficient tables, with the sign bit after it.
    @inline(__always)
    private mutating func readEvent(intra: Bool) -> Coefficient? {
        let code = Int(reader.peek(13))
        let entry: UInt32
        if code >= 1024 {
            let index = (code >> 6) &- 16
            entry = intra
                ? MPEG4Tables.intraCoefficients0[index]
                : MPEG4Tables.interCoefficients0[index]
        } else if code >= 256 {
            let index = (code >> 3) &- 32
            entry = intra
                ? MPEG4Tables.intraCoefficients1[index]
                : MPEG4Tables.interCoefficients1[index]
        } else if code >= 16 {
            let index = (code >> 1) &- 8
            entry = intra
                ? MPEG4Tables.intraCoefficients2[index]
                : MPEG4Tables.interCoefficients2[index]
        } else {
            return nil
        }
        let length = Int(entry >> 24)
        reader.skip(length &+ 1)
        return Coefficient(
            run: Int(entry & 0xFF),
            level: Int((entry >> 8) & 0xFF),
            last: (entry >> 16) & 0xFF != 0,
            negative: (code >> (12 &- length)) & 1 != 0
        )
    }

    /// An intra block's DC difference (`PV_DecodePredictedIntraDC`). Nil on a code error.
    mutating func readIntraDC(component: Int) -> Int? {
        guard let size = component < 4 ? readLumaDCSize() : readChromaDCSize() else { return nil }
        guard size > 0 else { return 0 }
        let code = reader.read(size)
        let value = code >> (size &- 1) == 0 ? -(code ^ ((1 << size) &- 1)) : code
        if size > 8 { reader.skip(1) }
        return value
    }

    /// `dct_dc_size_luminance`: sizes 12 down to 5 are a one after 11 to 4 zeros.
    private mutating func readLumaDCSize() -> Int? {
        var code = Int(reader.peek(11))
        var length = 11
        while length >= 4 {
            if code == 1 {
                reader.skip(length)
                return length &+ 1
            }
            code >>= 1
            length &-= 1
        }
        switch code {
        case 1: reader.skip(3); return 4
        case 2: reader.skip(3); return 3
        case 3: reader.skip(3); return 0
        default: break
        }
        code >>= 1
        switch code {
        case 2: reader.skip(2); return 2
        case 3: reader.skip(2); return 1
        default: return nil
        }
    }

    /// `dct_dc_size_chrominance`: sizes 12 down to 3 are a one after 11 to 2 zeros.
    private mutating func readChromaDCSize() -> Int {
        var code = Int(reader.peek(13)) >> 1
        var length = 12
        while length >= 3 {
            if code == 1 {
                reader.skip(length)
                return length
            }
            code >>= 1
            length &-= 1
        }
        reader.skip(2)
        return 3 &- code
    }
}
