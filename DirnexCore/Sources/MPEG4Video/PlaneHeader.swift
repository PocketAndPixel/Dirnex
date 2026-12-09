// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, vop.cpp's DecodeVOPHeader (frameworks/av,
// media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: it starts at the
// plane's start code, since the caller finds it, keeps the time fields for the caller's clock
// (docs/MPEG4-VIDEO.md ▸ B-pictures ▸ Time) rather than a time base of its own, and reads an
// interlaced layer's two field bits (▸ Interlacing ▸ The plane header).

/// A video object plane's header.
struct PlaneHeader {
    /// `vop_coding_type`.
    enum Kind: Int {
        case intra = 0, predicted, bidirectional, sprite
    }

    var kind = Kind.intra
    /// `modulo_time_base`: the whole seconds since the time base the plane counts from.
    var seconds = 0
    /// `vop_time_increment`: the ticks into that second.
    var increment = 0
    /// `vop_coded`: false repeats the reference picture.
    var coded = true
    /// `vop_rounding_type`, which a predicted plane carries.
    var roundingType = 0
    var intraDCThreshold = 0
    /// `top_field_first` and `alternate_vertical_scan_flag`, which a coded plane of an interlaced
    /// layer carries (docs/MPEG4-VIDEO.md ▸ Interlacing ▸ The plane header).
    var topFieldFirst = false
    var alternateScan = false
    var quantiser = 0
    /// `vop_fcode_forward`, or 0 for an intra plane.
    var forwardCode = 0
    /// `vop_fcode_backward`, which a B-plane carries.
    var backwardCode = 0

    /// Reads from the plane's start code. Nil when the header is malformed.
    init?(_ reader: inout BitReader, layer: MPEG4Layer) {
        reader.skip(32)
        guard let kind = Kind(rawValue: reader.read(2)) else { return nil }
        self.kind = kind
        while reader.readBit() {
            guard !reader.atEnd else { return nil }
            seconds += 1
        }
        guard reader.readBit() else { return nil }
        increment = reader.read(layer.timeIncrementBits)
        guard reader.readBit() else { return nil }
        coded = reader.readBit()
        guard coded else { return }
        if kind == .predicted { roundingType = reader.read(1) }
        if let complexity = layer.complexity {
            Self.skipComplexity(&reader, complexity, kind: kind)
        }
        intraDCThreshold = reader.read(3)
        if layer.interlaced {
            topFieldFirst = reader.readBit()
            alternateScan = reader.readBit()
        }
        quantiser = reader.read(layer.quantPrecision)
        guard quantiser > 0 else { return nil }
        if kind != .intra {
            forwardCode = reader.read(3)
            guard forwardCode > 0 else { return nil }
        }
        if kind == .bidirectional {
            backwardCode = reader.read(3)
            guard backwardCode > 0 else { return nil }
        }
    }

    /// The estimates the layer said each plane carries, which the decoder does not use.
    private static func skipComplexity(
        _ reader: inout BitReader,
        _ complexity: MPEG4Layer.ComplexityEstimation,
        kind: Kind
    ) {
        func skip(_ fields: Int, _ bit: Int, _ width: Int = 8) {
            if (fields >> bit) & 1 != 0 { reader.skip(width) }
        }
        skip(complexity.texture1, 3)
        skip(complexity.texture1, 0)
        skip(complexity.texture2, 3)
        skip(complexity.texture2, 2)
        skip(complexity.texture2, 1)
        skip(complexity.texture2, 0, 4)
        if kind != .intra {
            skip(complexity.texture1, 2)
            skip(complexity.texture1, 1)
            skip(complexity.motion, 5)
            skip(complexity.motion, 4)
            skip(complexity.motion, 2)
            skip(complexity.motion, 1)
            skip(complexity.motion, 0)
        }
        if kind == .bidirectional {
            skip(complexity.motion, 3)
        }
    }
}
