// Copyright (C) 1998-2009 PacketVideo
//
// Licensed under the Apache License, Version 2.0 (the "License"); you may not use this file
// except in compliance with the License. You may obtain a copy of the License at
// http://www.apache.org/licenses/LICENSE-2.0. Unless required by applicable law or agreed
// to in writing, software distributed under the License is distributed on an "AS IS"
// BASIS, WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
//
// Ported to Swift from Android's MPEG-4 decoder, bitstream.cpp (frameworks/av,
// media/module/codecs/m4v_h263/dec, tag android-16.0.0_r1), and changed: the reader holds the
// whole packet rather than refilling a cache, and reads past its end as zeros.

/// Reads a packet's bits, most significant first.
///
/// The bytes are copied into a buffer with zeros after them, so a read near the end never looks
/// past the allocation, and a read past the end gives zeros as the C decoder's cache does.
struct BitReader {
    private let bytes: UnsafeMutablePointer<UInt8>
    /// The packet's length in bits.
    let bitCount: Int
    /// The next bit to read.
    var position = 0

    /// Copies `packet` into a buffer the caller frees with `free()`.
    init(_ packet: UnsafeRawBufferPointer) {
        let padding = 16
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: packet.count + padding)
        buffer.initialize(repeating: 0, count: packet.count + padding)
        if let base = packet.baseAddress, !packet.isEmpty {
            buffer.update(from: base.assumingMemoryBound(to: UInt8.self), count: packet.count)
        }
        bytes = buffer
        bitCount = packet.count &* 8
    }

    func free() {
        bytes.deallocate()
    }

    /// True once every bit has been read.
    var atEnd: Bool {
        position >= bitCount
    }

    /// The next `count` bits (1 to 32) without consuming them.
    @inline(__always)
    func peek(_ count: Int) -> UInt32 {
        peek(count, at: position)
    }

    @inline(__always)
    private func peek(_ count: Int, at bit: Int) -> UInt32 {
        let byte = bit &>> 3
        guard byte < bitCount &>> 3 else { return 0 }
        let word = UnsafeRawPointer(bytes + byte).loadUnaligned(as: UInt64.self).bigEndian
        return UInt32(truncatingIfNeeded: (word &<< UInt64(bit & 7)) &>> UInt64(64 &- count))
    }

    @inline(__always)
    mutating func skip(_ count: Int) {
        position &+= count
    }

    @inline(__always)
    mutating func read(_ count: Int) -> Int {
        guard count > 0 else { return 0 }
        let value = peek(count)
        position &+= count
        return Int(value)
    }

    @inline(__always)
    mutating func readBit() -> Bool {
        read(1) != 0
    }

    /// The stuffing before the next byte boundary: 1 to 8 bits, since MPEG-4 always stuffs.
    var stuffingCount: Int {
        8 &- (position & 7)
    }

    /// `count` bits after the stuffing (`PV_BitstreamShowBitsByteAlign`).
    func peekAfterStuffing(_ count: Int) -> UInt32 {
        peek(count, at: position &+ stuffingCount)
    }

    /// Skips the stuffing, 1 to 8 bits (`PV_BitstreamByteAlign`).
    mutating func skipStuffing() {
        position &+= stuffingCount
    }

    /// Moves to the next byte boundary, if not on one (`BitstreamByteAlignNoForceStuffing`).
    mutating func alignToByte() {
        position = (position &+ 7) & ~7
    }

    /// True when the stuffing reads as a zero and then ones (`validStuffing`).
    var hasValidStuffing: Bool {
        let count = stuffingCount
        return peek(count) == (UInt32(1) &<< UInt32(count &- 1)) &- 1
    }

    /// The 32 bits at the next byte boundary, for finding a start code.
    var alignedWord: UInt32 {
        peek(32, at: (position &+ 7) & ~7)
    }
}
