import Foundation
import zlib

/// Undoes zlib (RFC 1950), which Matroska muxers wrap a track's frames in (`MatroskaFrameEncoding.zlib`):
/// every PGS track on this Mac and its shares (PLAN.md §M45 ▸ Slice 8).
enum ZlibInflate {
    /// The bytes `data` was made from, or `nil` when it is not one whole zlib stream, its checksum is
    /// wrong, or it would come to more than `limit` bytes.
    static func inflated(_ data: Data, limit: Int) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        guard inflateInit_(&stream, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            return nil
        }
        defer { inflateEnd(&stream) }
        var input = [UInt8](data)
        // A byte past the limit, so that a stream coming to just the limit has room to reach its end.
        let most = limit + 1
        // A display set comes out about twice as large as it is stored.
        var output = [UInt8](repeating: 0, count: min(most, max(4096, input.count * 4)))
        var status = Z_OK
        input.withUnsafeMutableBufferPointer { source in
            stream.next_in = source.baseAddress
            stream.avail_in = uInt(source.count)
            while status == Z_OK {
                let written = Int(stream.total_out)
                if written == output.count {
                    guard written < most else { return }
                    output += [UInt8](repeating: 0, count: min(most - written, written))
                }
                let room = output.count - written
                status = output.withUnsafeMutableBufferPointer { target in
                    stream.next_out = target.baseAddress! + written
                    stream.avail_out = uInt(room)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
            }
        }
        let count = Int(stream.total_out)
        guard status == Z_STREAM_END, count <= limit else { return nil }
        return Data(output[..<count])
    }
}
