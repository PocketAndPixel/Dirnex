import Foundation

/// What an MP4's or a MOV's track says of its picture or its sound, for Get Info (PLAN.md §M46 ▸
/// Slice 1): its length, its size as it plays, its codec's records, its rate and its channels.
///
/// Read from the track's headers and its first sample description: `tkhd` for the size and turn,
/// `mdhd` for the clock, `stsz` for the frame rate and the track's bytes, and the boxes inside the
/// description for the codec's configuration, colour, pixel shape and bit rate. Nothing of the samples
/// is read.
public struct MP4TrackShape: Equatable, Sendable {
    /// The media's length in seconds.
    public var duration: Double?
    public var sampleCount: Int?
    /// The picture's stored size, turned a quarter where the track's matrix turns it.
    public var width = 0
    public var height = 0
    /// `pasp`, where it is not square.
    public var pixelAspectRatio: MediaSampleFormat.PixelAspectRatio?
    /// The body of `avcC`, `hvcC` or `av1C`.
    public var codecConfiguration: Data?
    /// `colr`'s transfer characteristics, as ITU-T H.273 numbers them, where it gives them (`nclx`).
    public var transfer: Int?
    /// The Dolby Vision record (`dvcC`, `dvvC`, `dvwC`).
    public var dolbyVisionConfiguration: Data?
    /// The sound's rate, and its channels where a record of the codec's counts them.
    public var sampleRate: Double?
    public var channels: Int?
    public var bitDepth: Int?
    /// Bits a second: an AC-3's or E-AC-3's constant rate from `dac3` or `dec3`, or else the samples'
    /// sizes over the track's length, as FFmpeg reckons it, or else what `esds` or `btrt` declares.
    ///
    /// Measured before declared: on 2026-12-15 the action cameras' MP4s on this Mac declared 48 kbps of
    /// AAC in `esds` and held 188 kbps, and a phone's declared 96 and held 98.
    public var bitRate: Int?
    private var declaredBitRate: Int?
    /// The samples' bytes together, from `stsz`.
    public var byteCount: Int?
    /// The MPEG-4 object type an `esds` names (0x40 AAC, 0x6B MP3), and an AAC stream's configuration.
    public var objectType: UInt8?
    public var audioSpecificConfig: Data?

    public init() {}

    /// The shape `track` describes; `header` is its `tkhd`, `media` its `mdia`, `descriptions` its
    /// `stsd`.
    init(
        _ track: MP4Box,
        header: Data,
        media: MP4Box,
        descriptions: Data,
        kind: MP4Track.Kind,
        with reader: inout MP4BoxReader
    ) throws {
        let mediaHeader = try reader.body(["mdhd"], in: media.body) ?? Data()
        let isLong = MP4Bytes.uint8(mediaHeader, at: 0) == 1
        let timescale = MP4Bytes.uint32(mediaHeader, at: isLong ? 20 : 12)
        let length = isLong
            ? MP4Bytes.uint64(mediaHeader, at: 24)
            : UInt64(MP4Bytes.uint32(mediaHeader, at: 16))
        if timescale > 0, length > 0, length != UInt64(UInt32.max) {
            duration = Double(length) / Double(timescale)
        }
        if let table = try reader.box(["minf", "stbl"], in: media.body) {
            var sizes = try reader.box(["stsz"], in: table.body)
            if sizes == nil { sizes = try reader.box(["stz2"], in: table.body) }
            if let sizes {
                let head = try reader.prefix(of: sizes, count: 12)
                let count = MP4Bytes.uint32(head, at: 8)
                sampleCount = count > 0 ? Int(count) : nil
                if sizes.type == "stsz", kind == .picture || kind == .sound {
                    byteCount = try Self.byteCount(sizes, head: head, with: &reader)
                }
            }
        }
        let entryEnd = 8 + Int(MP4Bytes.uint32(descriptions, at: 8))
        switch kind {
        case .picture: readPicture(header: header, descriptions: descriptions, entryEnd: entryEnd)
        case .sound: readSound(descriptions: descriptions, entryEnd: entryEnd)
        case .text, .other: break
        }
        if bitRate == nil, let byteCount, let duration, duration > 0 {
            bitRate = Self.positive(UInt32(clamping: Int(Double(byteCount) * 8 / duration)))
        }
        bitRate = bitRate ?? declaredBitRate
    }

    /// The most of `stsz`'s table read to add its sizes up: 2 million samples, over 9 hours of film at
    /// 60 frames a second.
    private static let sizeTableLimit = 8 << 20

    /// The bytes `stsz` gives its samples: one size for all of them, or a table of each one's.
    private static func byteCount(_ sizes: MP4Box, head: Data, with reader: inout MP4BoxReader) throws -> Int? {
        let common = Int(MP4Bytes.uint32(head, at: 4))
        let count = Int(MP4Bytes.uint32(head, at: 8))
        guard count > 0 else { return nil }
        if common > 0 { return common * count }
        guard count * 4 <= sizeTableLimit else { return nil }
        let table = try reader.prefix(of: sizes, count: 12 + count * 4)
        guard table.count == 12 + count * 4 else { return nil }
        return stride(from: 12, to: table.count, by: 4).reduce(0) { $0 + Int(
            MP4Bytes.uint32(table, at: $1)
        ) }
    }

    /// Frames a second, on average over the track.
    public var frameRate: Double? {
        guard let duration, duration > 0, let sampleCount else { return nil }
        return Double(sampleCount) / duration
    }

    // MARK: - Pictures

    /// A visual sample entry holds its stored size 24 bytes into its body and its own boxes 78 bytes in;
    /// its body starts 16 bytes into `stsd`'s.
    private mutating func readPicture(header: Data, descriptions: Data, entryEnd: Int) {
        width = Int(MP4Bytes.uint16(descriptions, at: 40))
        height = Int(MP4Bytes.uint16(descriptions, at: 42))
        if Self.isTurned(header) { swap(&width, &height) }
        for (type, body) in Self.boxes(in: descriptions, from: 94, to: entryEnd) {
            switch type {
            case "avcC", "hvcC", "av1C": codecConfiguration = body
            case "dvcC", "dvvC", "dvwC": dolbyVisionConfiguration = body
            case "colr" where MP4Bytes.fourCC(body, at: 0) == "nclx":
                transfer = Int(MP4Bytes.uint16(body, at: 6))
            case "pasp":
                let across = Int(MP4Bytes.uint32(body, at: 0))
                let down = Int(MP4Bytes.uint32(body, at: 4))
                if across > 0, down > 0, across != down {
                    pixelAspectRatio = .init(horizontal: across, vertical: down)
                }
            case "btrt": declaredBitRate = Self.positive(MP4Bytes.uint32(body, at: 8))
            default: break
            }
        }
    }

    /// Whether `tkhd`'s matrix turns the picture a quarter, either way: a phone's portrait movie is
    /// stored on its side with `a` and `d` zero.
    private static func isTurned(_ header: Data) -> Bool {
        let matrix = MP4Bytes.uint8(header, at: 0) == 1 ? 52 : 40
        return MP4Bytes.uint32(header, at: matrix) == 0 && MP4Bytes.uint32(header, at: matrix + 16) == 0
            && MP4Bytes.uint32(header, at: matrix + 4) != 0
    }

    // MARK: - Sounds

    /// A sound sample entry: version 0 (every MP4's) has its rate in 16.16 and its own boxes 20 bytes
    /// on; QuickTime's version 1 adds 16 bytes before the boxes, and version 2 keeps the rate as a
    /// double and the channels as a 32-bit count, with the boxes 56 bytes on.
    private mutating func readSound(descriptions: Data, entryEnd: Int) {
        let version = MP4Bytes.uint16(descriptions, at: 24)
        var boxesStart = 44
        switch version {
        case 2:
            sampleRate = Double(bitPattern: MP4Bytes.uint64(descriptions, at: 48))
            channels = Self.positive(MP4Bytes.uint32(descriptions, at: 56))
            bitDepth = Self.positive(MP4Bytes.uint32(descriptions, at: 64))
            boxesStart = 80
        default:
            sampleRate = Double(MP4Bytes.uint32(descriptions, at: 40) >> 16)
            channels = Self.positive(UInt32(MP4Bytes.uint16(descriptions, at: 32)))
            bitDepth = Self.positive(UInt32(MP4Bytes.uint16(descriptions, at: 34)))
            // ISO's version 1 has its boxes where version 0 has; QuickTime's has 16 bytes more first.
            if version == 1, Self.boxes(in: descriptions, from: 44, to: entryEnd).isEmpty {
                boxesStart = 60
            }
        }
        if sampleRate.map({ !$0.isFinite || $0 <= 0 }) ?? false { sampleRate = nil }
        // An AC-3 or E-AC-3 entry's own count is always 2 (ETSI TS 102 366 §F.3): only its box says.
        if ["ac-3", "ec-3"].contains(MP4Bytes.fourCC(descriptions, at: 12)) { channels = nil }
        readSoundBoxes(Self.boxes(in: descriptions, from: boxesStart, to: entryEnd))
    }

    private mutating func readSoundBoxes(_ boxes: [(String, Data)]) {
        for (type, body) in boxes {
            switch type {
            case "esds": readElementaryStream(body)
            // QuickTime wraps an MP4 audio's boxes in `wave`.
            case "wave": readSoundBoxes(Self.boxes(in: body, from: 0, to: body.count))
            case "dac3": readAC3(body)
            case "dec3": readEnhancedAC3(body)
            case "btrt": declaredBitRate = declaredBitRate ?? Self.positive(
                    MP4Bytes.uint32(body, at: 8)
                )
            default: break
            }
        }
    }

    /// `esds` (ISO/IEC 14496-1 §7.2.6): a version and flags, then an `ES_Descriptor` holding a
    /// `DecoderConfigDescriptor`, which holds the object type, the average bit rate and the codec's own
    /// configuration.
    private mutating func readElementaryStream(_ body: Data) {
        var reader = DescriptorReader(bytes: [UInt8](body.dropFirst(4)))
        guard let stream = reader.next(), stream.tag == 3, stream.body.count >= 3 else { return }
        let flags = stream.body[2]
        var skip = 3
        if flags & 0x80 != 0 { skip += 2 }
        if flags & 0x40 != 0, stream.body.count > skip { skip += 1 + Int(stream.body[skip]) }
        if flags & 0x20 != 0 { skip += 2 }
        var inner = DescriptorReader(bytes: Array(stream.body.dropFirst(skip)))
        while let descriptor = inner.next() {
            guard descriptor.tag == 4, descriptor.body.count >= 13 else { continue }
            objectType = descriptor.body[0]
            let average = descriptor.body[9..<13].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            declaredBitRate = Self.positive(average)
            var specific = DescriptorReader(bytes: Array(descriptor.body.dropFirst(13)))
            if let info = specific.next(), info.tag == 5 {
                audioSpecificConfig = Data(info.body)
            }
        }
        if let config = audioSpecificConfig.flatMap(AACAudioConfiguration.init) {
            channels = config.channels ?? channels
            sampleRate = config.outputSampleRate ?? sampleRate
        }
    }

    /// `dac3` (ETSI TS 102 366 §F.4): the coding mode and LFE flag give the channels, the rate code the
    /// bit rate.
    ///
    /// A box of zeros says nothing: measured 2026-12-15, a series of UHD MP4s on the NAS share carries
    /// E-AC-3 7.1 in `ac-3` entries whose `dac3` is all zeros, which would read as 2 channels at 32 kbps.
    private mutating func readAC3(_ body: Data) {
        let bits = UInt32(MP4Bytes.uint8(body, at: 0)) << 16 | UInt32(MP4Bytes.uint16(body, at: 1))
        guard bits != 0 else { return }
        let mode = Int(bits >> 11 & 0x07)
        let lowFrequency = Int(bits >> 10 & 0x01)
        channels = Self.ac3Channels[mode] + lowFrequency
        let rates = [
            32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 448, 512, 576, 640
        ]
        let code = Int(bits >> 5 & 0x1F)
        if rates.indices.contains(code) { bitRate = rates[code] * 1000 }
    }

    /// The full-band channels of each AC-3 coding mode, the first being two mono programs.
    private static let ac3Channels = [2, 1, 2, 3, 3, 4, 4, 5]

    /// `dec3` (ETSI TS 102 366 §F.6): the data rate in kilobits, then for each independent substream
    /// its coding mode, LFE flag and, where dependent substreams add channels, which. The first
    /// independent substream is the programme; a further one is another programme, not more channels.
    private mutating func readEnhancedAC3(_ body: Data) {
        var bits = ForwardBitReader([UInt8](body))
        bitRate = Self.positive(UInt32(bits.read(13)) * 1000)
        _ = bits.read(3)
        // fscod, bsid, a reserved bit, asvc, bsmod.
        _ = bits.read(12)
        let mode = bits.read(3)
        let lowFrequency = bits.read(1)
        _ = bits.read(3)
        let dependents = bits.read(4)
        let locations = dependents > 0 ? bits.read(9) : 0
        guard !bits.isExhausted else { return }
        // `chan_loc`, first bit first: Lc/Rc, Lrs/Rrs, Cs, Ts, Lsd/Rsd, Lw/Rw, Lvh/Rvh, Cvh, LFE2.
        let added = [2, 2, 1, 1, 2, 2, 2, 1, 1].enumerated().reduce(0) { sum, entry in
            locations >> (8 - entry.offset) & 1 == 1 ? sum + entry.element : sum
        }
        channels = Self.ac3Channels[mode] + lowFrequency + added
    }

    // MARK: - Boxes inside a description

    /// The boxes from `start` to `end` of `data`, each as its type and body, stopping at the first that
    /// does not fit.
    static func boxes(in data: Data, from start: Int, to end: Int) -> [(String, Data)] {
        var found: [(String, Data)] = []
        var index = start
        let end = min(end, data.count)
        while index + 8 <= end {
            let size = Int(MP4Bytes.uint32(data, at: index))
            guard size >= 8, index + size <= end else { break }
            let body = data.subdata(in: data.startIndex + index + 8..<data.startIndex + index + size)
            found.append((MP4Bytes.fourCC(data, at: index + 4), body))
            index += size
        }
        return found
    }

    private static func positive(_ value: UInt32) -> Int? {
        value > 0 ? Int(value) : nil
    }
}

/// MPEG-4 Systems descriptors: a tag byte, then a length in up to four bytes of seven bits each.
private struct DescriptorReader {
    let bytes: [UInt8]
    var index = 0

    mutating func next() -> (tag: UInt8, body: [UInt8])? {
        guard index < bytes.count else { return nil }
        let tag = bytes[index]
        index += 1
        var length = 0
        for _ in 0..<4 {
            guard index < bytes.count else { return nil }
            let byte = bytes[index]
            index += 1
            length = length << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 { break }
        }
        guard index + length <= bytes.count else { return nil }
        defer { index += length }
        return (tag, Array(bytes[index..<index + length]))
    }
}
