// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, vop.cpp's DecodeVOLHeader (frameworks/av,
// media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: it starts at the
// layer's start code, accepts any object type, records a tool it cannot decode rather than
// failing, so that a caller can say why a stream is refused, and accepts interlacing and quarter-pel
// (docs/MPEG4-VIDEO.md), which Android's decoder refuses.

/// A video object layer's header: what its pictures need, and the first tool in it this decoder
/// does not read.
public struct MPEG4Layer: Sendable, Equatable {
    /// `video_object_type_indication`: 1 for the simple profile, 17 for the advanced simple one.
    public internal(set) var objectType = 0
    public internal(set) var verid = 1
    /// The picture's size as shown; the decoder works in whole macroblocks.
    public internal(set) var width = 0
    public internal(set) var height = 0
    /// `low_delay`, when the layer states it. False allows B-pictures.
    public internal(set) var lowDelay: Bool?
    public internal(set) var timeIncrementResolution = 0
    public internal(set) var timeIncrementBits = 0
    /// `interlaced`: each picture may be coded as two fields (docs/MPEG4-VIDEO.md ▸ Interlacing).
    public internal(set) var interlaced = false
    /// `quarter_sample`: vectors count quarter samples (docs/MPEG4-VIDEO.md ▸ Quarter-pel).
    public internal(set) var quarterPel = false
    /// `quant_type`: MPEG quantisation with matrices, rather than H.263's.
    public internal(set) var mpegQuantisation = false
    public internal(set) var resyncMarkersDisabled = true
    /// The first tool the decoder cannot read, or nil when it reads them all.
    public internal(set) var unsupportedTool: String?

    var quantPrecision = 5
    /// `iqmat` and `niqmat`, in raster order; the intra one's DC entry is 0.
    var intraMatrix = MPEG4Tables.defaultIntraMatrix
    var interMatrix = MPEG4Tables.defaultInterMatrix
    var complexity: ComplexityEstimation?

    /// The fields a plane header carries when the layer turns complexity estimation on.
    struct ComplexityEstimation: Sendable, Equatable {
        var method = 0
        var texture1 = 0
        var texture2 = 0
        var motion = 0
    }

    /// Parses the first layer header in `configuration`, the bytes before a stream's first plane
    /// (the `esds` contents, or an AVI's extra data). Nil when there is none or it is malformed.
    public init?(configuration: [UInt8]) {
        guard let start = Self.layerStart(in: configuration) else { return nil }
        let parsed = configuration.withUnsafeBytes { raw -> MPEG4Layer? in
            var reader = BitReader(UnsafeRawBufferPointer(rebasing: raw[start...]))
            defer { reader.free() }
            var layer = MPEG4Layer()
            return layer.parse(&reader) ? layer : nil
        }
        guard let parsed else { return nil }
        self = parsed
    }

    private init() {}

    /// The offset of the first `00 00 01 2x` start code.
    static func layerStart(in bytes: [UInt8]) -> Int? {
        guard bytes.count >= 4 else { return nil }
        var index = 0
        while index + 3 < bytes.count {
            if bytes[index] == 0, bytes[index + 1] == 0, bytes[index + 2] == 1,
               bytes[index + 3] & 0xF0 == 0x20 {
                return index
            }
            index += 1
        }
        return nil
    }

    var macroblockColumns: Int {
        (width + 15) / 16
    }

    var macroblockRows: Int {
        (height + 15) / 16
    }

    /// Reads from the start code to the end of the header; false when it is malformed.
    private mutating func parse(_ reader: inout BitReader) -> Bool {
        reader.skip(32 + 1)
        objectType = reader.read(8)
        if reader.readBit() {
            verid = reader.read(4)
            reader.skip(3)
        }
        let aspect = reader.read(4)
        guard aspect != 0 else { return false }
        if aspect == 0xF { reader.skip(16) }
        guard parseControlParameters(&reader) else { return false }
        if reader.read(2) != 0 { return unsupported("a shape other than a rectangle") }
        guard parseTimingAndSize(&reader) else { return false }
        interlaced = reader.readBit()
        if !reader.readBit() { return unsupported("overlapped block motion compensation") }
        if reader.read(verid == 1 ? 1 : 2) != 0 { return unsupported("sprites") }
        guard parseQuantisation(&reader) else { return false }
        if verid != 1 { quarterPel = reader.readBit() }
        guard parseComplexity(&reader) else { return false }
        guard unsupportedTool == nil else { return true }
        return parseResilience(&reader)
    }

    /// `resync_marker_disable`, and the tools after it, which the decoder does not read.
    private mutating func parseResilience(_ reader: inout BitReader) -> Bool {
        resyncMarkersDisabled = reader.readBit()
        if reader.readBit() { return unsupported("data partitioning") }
        if verid != 1 {
            if reader.readBit() { return unsupported("newpred") }
            if reader.readBit() { return unsupported("reduced resolution") }
        }
        if reader.readBit() { return unsupported("scalability") }
        return true
    }

    private mutating func unsupported(_ tool: String) -> Bool {
        unsupportedTool = unsupportedTool ?? tool
        return true
    }

    private mutating func parseControlParameters(_ reader: inout BitReader) -> Bool {
        guard reader.readBit() else { return true }
        if reader.read(2) != 1 { _ = unsupported("a chroma format other than 4:2:0") }
        lowDelay = reader.readBit()
        guard reader.readBit() else { return true }
        // first_half_bit_rate, latter_half_bit_rate, first_half_vbv_buffer_size, its latter
        // half and first_half_vbv_occupancy, each closed by a marker; then latter_half_vbv_occupancy.
        for width in [15, 15, 15] {
            reader.skip(width)
            guard reader.readBit() else { return false }
        }
        reader.skip(3 + 11)
        guard reader.readBit() else { return false }
        reader.skip(15)
        return reader.readBit()
    }

    private mutating func parseTimingAndSize(_ reader: inout BitReader) -> Bool {
        guard reader.readBit() else { return false }
        timeIncrementResolution = reader.read(16)
        guard timeIncrementResolution > 0 else { return false }
        timeIncrementBits = Self.bitCount(timeIncrementResolution - 1)
        guard reader.readBit() else { return false }
        if reader.readBit() { reader.skip(timeIncrementBits) }
        guard reader.readBit() else { return false }
        width = reader.read(13)
        guard reader.readBit() else { return false }
        height = reader.read(13)
        guard reader.readBit() else { return false }
        return width > 0 && height > 0
    }

    /// `CalcNumBits`: the bits needed for `value`, at least one.
    static func bitCount(_ value: Int) -> Int {
        var bits = 1
        var rest = value >> 1
        while rest > 0 {
            bits += 1
            rest >>= 1
        }
        return bits
    }

    private mutating func parseQuantisation(_ reader: inout BitReader) -> Bool {
        if reader.readBit() {
            quantPrecision = reader.read(4)
            if reader.read(4) != 8 { _ = unsupported("samples of other than 8 bits") }
        }
        mpegQuantisation = reader.readBit()
        guard mpegQuantisation else { return true }
        if reader.readBit() {
            guard let matrix = Self.readMatrix(&reader) else { return false }
            intraMatrix = matrix
        }
        intraMatrix[0] = 0
        if reader.readBit() {
            guard let matrix = Self.readMatrix(&reader) else { return false }
            interMatrix = matrix
        }
        return true
    }

    /// Up to 64 bytes in zigzag order, ended by a zero; the rest repeat the last one.
    private static func readMatrix(_ reader: inout BitReader) -> [Int32]? {
        var matrix = [Int32](repeating: 0, count: 64)
        var index = 0
        while index < 64 {
            let value = Int32(reader.read(8))
            if value == 0 { break }
            matrix[Int(MPEG4Tables.scans[index])] = value
            index += 1
        }
        guard index > 0 else { return nil }
        let last = matrix[Int(MPEG4Tables.scans[index - 1])]
        for rest in index..<64 {
            matrix[Int(MPEG4Tables.scans[rest])] = last
        }
        return matrix
    }

    private mutating func parseComplexity(_ reader: inout BitReader) -> Bool {
        guard !reader.readBit() else { return true }
        var estimation = ComplexityEstimation()
        estimation.method = reader.read(2)
        guard estimation.method < 2 else { return unsupported("complexity estimation") }
        if !reader.readBit() { return unsupported("shape complexity estimation") }
        if !reader.readBit() { estimation.texture1 = reader.read(4) }
        guard reader.readBit() else { return false }
        if !reader.readBit() { estimation.texture2 = reader.read(4) }
        if !reader.readBit() { estimation.motion = reader.read(6) }
        guard reader.readBit() else { return false }
        if estimation.method == 1, !reader.readBit() {
            return unsupported("version 2 complexity estimation")
        }
        complexity = estimation
        return true
    }
}
