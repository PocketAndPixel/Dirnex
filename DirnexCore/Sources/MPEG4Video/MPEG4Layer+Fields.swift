// Written from docs/MPEG4-VIDEO.md ▸ Interlacing ▸ The plane header, which describes FFmpeg's decoder
// in our own words. Nothing here is translated from FFmpeg's code.

extension MPEG4Layer {
    /// Whether the picture in `packet` shows its top field first, as the first coded plane in it
    /// says: nil in a layer that is not interlaced, or for a packet with no coded plane, such as one
    /// that repeats the picture before. FFmpeg marks every picture of an interlaced layer interlaced,
    /// in the order its plane states.
    public func topFieldFirst(_ packet: [UInt8]) -> Bool? {
        guard interlaced else { return nil }
        return packet.withUnsafeBytes { raw -> Bool? in
            var index = 0
            while index + 3 < raw.count {
                guard raw[index] == 0, raw[index + 1] == 0, raw[index + 2] == 1, raw[index + 3] == 0xB6
                else {
                    index += 1
                    continue
                }
                var reader = BitReader(UnsafeRawBufferPointer(rebasing: raw[index...]))
                let header = PlaneHeader(&reader, layer: self)
                reader.free()
                if let header, header.coded { return header.topFieldFirst }
                index += 4
            }
            return nil
        }
    }
}
