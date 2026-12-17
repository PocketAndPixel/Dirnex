import Foundation

@testable import DirnexCore

/// Builds the boxes of an MP4 a byte at a time, for what FFmpeg's fixtures never write (PLAN.md §M45 ▸
/// Slice 7): 64-bit sizes and tables, a forced flag, an extended language, edit lists.
enum MP4TestWriter {
    static func box(_ type: String, _ contents: [UInt8]...) -> [UInt8] {
        let body = contents.flatMap(\.self)
        return be32(body.count + 8) + Array(type.utf8) + body
    }

    static func be16(_ value: Int) -> [UInt8] { [UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)] }

    static func be32(_ value: Int) -> [UInt8] { be16(value >> 16) + be16(value) }

    static func be64(_ value: Int) -> [UInt8] { be32(value >> 32) + be32(value) }

    /// A text track with one sample a line, `lines` its samples' bytes with each one's length in ticks.
    struct TextTrack {
        var id = 2
        var handlerType = "text"
        var handlerName: [UInt8] = Array("full".utf8) + [0]
        var format = "tx3g"
        var displayFlags = 0
        var timescale = 1000
        /// The media header's language, packed or a Macintosh number; "rus" here.
        var language = 0x4AB3
        var extendedLanguage: String?
        var isLong = false
        var samples: [(bytes: [UInt8], duration: Int)] = []
        /// How many samples each chunk holds, each chunk's bytes four apart.
        var chunks: [Int] = []
        var edits: [(duration: Int, start: Int)]?

        /// The samples' bytes as the chunks keep them, and each chunk's place from the first.
        var laidOut: (bytes: [UInt8], places: [Int]) {
            var bytes: [UInt8] = []
            var places: [Int] = []
            var next = 0
            for count in chunks {
                places.append(bytes.count)
                for _ in 0..<count {
                    bytes += samples[next].bytes
                    next += 1
                }
                bytes += [0xEE, 0xEE, 0xEE, 0xEE]
            }
            return (bytes, places)
        }

        private func sampleTable(dataOffset: Int) -> [UInt8] {
            let entry = box(
                format,
                [UInt8](repeating: 0, count: 6),
                be16(1),
                be32(displayFlags),
                [UInt8](repeating: 0, count: 26)
            )
            let places = laidOut.places
            let offsets = isLong
                ? box("co64", be32(0), be32(places.count), places.flatMap { be64($0 + dataOffset) })
                : box("stco", be32(0), be32(places.count), places.flatMap { be32($0 + dataOffset) })
            return box(
                "stbl",
                box("stsd", be32(0), be32(1), entry),
                box(
                    "stts",
                    be32(0),
                    be32(samples.count),
                    samples.flatMap { be32(1) + be32($0.duration) }
                ),
                box(
                    "stsc",
                    be32(0),
                    be32(chunks.count),
                    chunks.enumerated().flatMap { be32($0 + 1) + be32($1) + be32(1) }
                ),
                box(
                    "stsz",
                    be32(0),
                    be32(0),
                    be32(samples.count),
                    samples.flatMap { be32($0.bytes.count) }
                ),
                offsets
            )
        }

        func trak(dataOffset: Int) -> [UInt8] {
            let total = samples.reduce(0) { $0 + $1.duration }
            let head = isLong
                ? [1, 0, 0, 1] + be64(0) + be64(0) + be32(id) + be32(0) + be64(total) + [UInt8](
                    repeating: 0,
                    count: 8
                )
                : [0, 0, 0, 1] + be32(0) + be32(0) + be32(id) + be32(0) + be32(total) + [UInt8](
                    repeating: 0,
                    count: 8
                )
            let tail = be16(0) + be16(5) + be16(0) + be16(0) + [UInt8](repeating: 0, count: 44)
            let mediaHeader = (isLong
                ? [1, 0, 0, 0] + be64(0) + be64(0) + be32(timescale) + be64(total)
                : be32(0) + be32(0) + be32(0) + be32(timescale) + be32(total)) + be16(language) + be16(
                0
            )
            let editList = edits.map { edits in
                box("edts", box("elst", isLong ? [1, 0, 0, 0] : be32(0), be32(edits.count), edits.flatMap { edit in
                    (
                        isLong ? be64(edit.duration) + be64(edit.start) : be32(edit.duration) + be32(
                            edit.start
                        )
                    )
                        + be32(0x10000)
                }))
            } ?? []
            let tag = extendedLanguage.map { box("elng", be32(0), Array($0.utf8) + [0]) } ?? []
            return box(
                "trak",
                box("tkhd", head + tail),
                editList,
                box(
                    "mdia",
                    box("mdhd", mediaHeader),
                    box(
                        "hdlr",
                        be32(0),
                        be32(0),
                        Array(handlerType.utf8),
                        [UInt8](repeating: 0, count: 12),
                        handlerName
                    ),
                    tag,
                    box("minf", sampleTable(dataOffset: dataOffset))
                )
            )
        }
    }

    /// A file of `track` alone, its samples in an `mdat` before the `moov`, with a 64-bit size for a long
    /// track. `movieTimescale` is what its edits count in, and `brand` is the `ftyp`'s, none for `nil`, as
    /// an old QuickTime movie has none.
    static func file(_ track: TextTrack, movieTimescale: Int = 600, brand: String? = "isom") -> Data {
        let start = brand.map { box("ftyp", Array($0.utf8), be32(0)) } ?? []
        let samples = track.laidOut.bytes
        let data = track.isLong
            ? be32(1) + Array("mdat".utf8) + be64(samples.count + 16) + samples
            : box("mdat", samples)
        let header = box(
            "mvhd",
            track.isLong
                ? [1, 0, 0, 0] + be64(0) + be64(0) + be32(movieTimescale) + be64(0)
                : be32(0) + be32(0) + be32(0) + be32(movieTimescale) + be32(0)
        )
        let dataOffset = start.count + (track.isLong ? 16 : 8)
        return Data(start + data + box("moov", header, track.trak(dataOffset: dataOffset)))
    }

    /// A sample holding `text`'s bytes, then `boxes`.
    static func sample(_ text: [UInt8], _ boxes: [UInt8]...) -> [UInt8] {
        be16(text.count) + text + boxes.flatMap(\.self)
    }

    static func sample(_ text: String) -> [UInt8] { sample(Array(text.utf8)) }

    /// One run of a `styl` box: from one character up to another, in a face.
    struct Face {
        let from: Int
        let to: Int
        let flags: Int

        init(_ from: Int, _ to: Int, _ flags: Int) {
            self.from = from
            self.to = to
            self.flags = flags
        }
    }

    /// A `styl` box of `runs`.
    static func styles(_ runs: [Face]) -> [UInt8] {
        box("styl", be16(runs.count), runs.flatMap { run in
            be16(run.from) + be16(run.to) + be16(1) + [UInt8(run.flags), 18] + be32(-1 & 0xFFFF_FFFF)
        })
    }
}
