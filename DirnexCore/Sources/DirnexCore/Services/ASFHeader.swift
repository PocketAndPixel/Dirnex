import Foundation

/// Why an ASF file could not be read.
public enum ASFError: Error, Equatable, Sendable {
    /// No ASF header object at the start.
    case notASF
    /// The bytes at `offset` break the format: an object smaller than its own header, a header too big.
    case malformed(offset: UInt64)
    /// The file ends before its data object.
    case truncated
}

/// A GUID as ASF stores it: its first three fields little-endian, the rest in order.
struct ASFGUID: Hashable, Sendable {
    let bytes: [UInt8]

    /// The GUID written the usual way, `75B22630-668E-11CF-A6D9-00AA0062CE6C`.
    init(_ text: String) {
        let hex = text.filter { $0 != "-" }
        let values = stride(from: 0, to: hex.count, by: 2).map { offset -> UInt8 in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16) ?? 0
        }
        bytes = values[0..<4].reversed() + values[4..<6].reversed() + values[6..<8].reversed()
            + values[8..<16]
    }

    /// The 16 bytes at `index` of `data`, or zeros where it ends first.
    init(_ data: Data, at index: Int) {
        let start = data.startIndex + index
        guard start >= data.startIndex, start + 16 <= data.endIndex else {
            bytes = [UInt8](repeating: 0, count: 16)
            return
        }
        bytes = [UInt8](data[start..<start + 16])
    }

    static let header = ASFGUID("75B22630-668E-11CF-A6D9-00AA0062CE6C")
    static let data = ASFGUID("75B22636-668E-11CF-A6D9-00AA0062CE6C")
    static let simpleIndex = ASFGUID("33000890-E5B1-11CF-89F4-00A0C90349CB")
    static let fileProperties = ASFGUID("8CABDCA1-A947-11CF-8EE4-00C00C205365")
    static let streamProperties = ASFGUID("B7DC0791-A9B7-11CF-8EE6-00C00C205365")
    static let headerExtension = ASFGUID("5FBF03B5-A92E-11CF-8EE3-00C00C205365")
    static let extendedStreamProperties = ASFGUID("14E6A5CB-C672-4332-8399-A96952065B5A")
    static let extendedContentDescription = ASFGUID("D2D0A440-E307-11D2-97F0-00A0C95EA850")
    static let metadata = ASFGUID("C5F8CBEA-5BAF-4877-8467-AA8C44FA4CCA")
    static let metadataLibrary = ASFGUID("44231C94-9498-49D1-A141-1D134E457054")
    static let languageList = ASFGUID("7C4346A9-EFE0-4BFC-B229-393EDE415C85")
    static let audioMedia = ASFGUID("F8699E40-5B4D-11CF-A8FD-00805F5C442B")
    static let videoMedia = ASFGUID("BC19EFC0-5B4D-11CF-A8FD-00805F5C442B")
    static let audioSpread = ASFGUID("BFC3CD50-618F-11CF-8BB2-00AA00B4E220")
    static let sampleDuration = ASFGUID("C6BD9450-867F-4907-83A3-C77921B733AD")
}

/// The file properties object: the file's sizes, durations and packet sizes.
public struct ASFFileProperties: Equatable, Sendable {
    public var fileSize: UInt64 = 0
    public var packetCount: UInt64 = 0
    /// How long the file plays, in 100 ns, preroll included.
    public var playDuration: UInt64 = 0
    /// How long it takes to send, in 100 ns.
    public var sendDuration: UInt64 = 0
    /// Milliseconds every presentation time runs ahead of the file's start, which FFmpeg takes from
    /// the field's low 32 bits.
    public var preroll: UInt32 = 0
    public var flags: UInt32 = 0
    public var minimumPacketSize: UInt32 = 0
    public var maximumPacketSize: UInt32 = 0
    public var maximumBitrate: UInt32 = 0

    public init() {}

    /// Whether the file is a broadcast, whose sizes and durations may not be filled in.
    public var isBroadcast: Bool { flags & 1 != 0 }
}

/// The objects a header holds that a player needs, read one at a time as the walk meets them
/// (docs/WINDOWS-MEDIA.md ▸ ASF). Streams are put together at the end, since the extended stream
/// properties, the metadata and the language list may each come before or after the stream they name.
struct ASFHeaderObjects {
    var properties: ASFFileProperties?
    private var streams: [ASFStream] = []
    private var extended: [Int: ExtendedProperties] = [:]
    private var aspect: [Int: (x: UInt64?, y: UInt64?)] = [:]
    private var languages: [String] = []

    /// What the extended stream properties say of a stream.
    private struct ExtendedProperties {
        var languageIndex: Int
        var averageFrameTime: UInt64
        var payloadExtensions: [ASFStream.PayloadExtension]
    }

    /// Read the object `id` whose body (after its GUID and size) is `body`.
    mutating func read(_ id: ASFGUID, body: Data) {
        switch id {
        case .fileProperties: readFileProperties(body)
        case .streamProperties: readStream(body)
        case .headerExtension: readExtension(body)
        case .extendedStreamProperties: readExtendedStream(body)
        case .metadata, .metadataLibrary: readMetadata(body)
        case .extendedContentDescription: readContentDescription(body)
        case .languageList: readLanguages(body)
        default: break
        }
    }

    /// The streams, each with what the other objects say of it, in the order the file lists them.
    func finishedStreams() -> [ASFStream] {
        streams.map { stream in
            var stream = stream
            if let extended = extended[stream.number] {
                stream.payloadExtensions = extended.payloadExtensions
                if languages.indices.contains(extended.languageIndex) {
                    stream.language = languages[extended.languageIndex]
                }
                if extended.averageFrameTime > 0 {
                    stream.averageFrameDuration = Int64(clamping: extended.averageFrameTime) &* 100
                }
            }
            if stream.kind == .video {
                let own = aspect[stream.number]
                let shared = aspect[0]
                if let x = own?.x, let y = own?.y, x > 0, y > 0 {
                    stream.pixelAspectRatio = Self.ratio(x, y)
                } else if let x = shared?.x, let y = shared?.y, x > 0, y > 0 {
                    stream.pixelAspectRatio = Self.ratio(x, y)
                }
            }
            return stream
        }
    }

    /// `x`:`y` in lowest terms, or `nil` for a square pixel, which needs no saying.
    private static func ratio(_ x: UInt64, _ y: UInt64) -> MediaSampleFormat.PixelAspectRatio? {
        var (divisor, rest) = (x, y)
        while rest != 0 { (divisor, rest) = (rest, divisor % rest) }
        let horizontal = Int(clamping: x / divisor)
        let vertical = Int(clamping: y / divisor)
        return horizontal == vertical ? nil : .init(horizontal: horizontal, vertical: vertical)
    }

    private mutating func readFileProperties(_ body: Data) {
        guard body.count >= 80 else { return }
        var properties = ASFFileProperties()
        properties.fileSize = RIFFBytes.uint64(body, at: 16)
        properties.packetCount = RIFFBytes.uint64(body, at: 32)
        properties.playDuration = RIFFBytes.uint64(body, at: 40)
        properties.sendDuration = RIFFBytes.uint64(body, at: 48)
        properties.preroll = RIFFBytes.uint32(body, at: 56)
        properties.flags = RIFFBytes.uint32(body, at: 64)
        properties.minimumPacketSize = RIFFBytes.uint32(body, at: 68)
        properties.maximumPacketSize = RIFFBytes.uint32(body, at: 72)
        properties.maximumBitrate = RIFFBytes.uint32(body, at: 76)
        self.properties = properties
    }

    private mutating func readStream(_ body: Data) {
        guard body.count >= 54 else { return }
        let type = ASFGUID(body, at: 0)
        let correction = ASFGUID(body, at: 16)
        let typeLength = Int(RIFFBytes.uint32(body, at: 40))
        let correctionLength = Int(RIFFBytes.uint32(body, at: 44))
        let flags = RIFFBytes.uint16(body, at: 48)
        let typeSpecific = Data(body.dropFirst(54).prefix(typeLength))
        let correctionData = Data(body.dropFirst(54 + typeLength).prefix(correctionLength))
        var stream = ASFStream()
        stream.number = Int(flags & 0x7F)
        stream.isEncrypted = flags & 0x8000 != 0
        switch type {
        case .audioMedia:
            stream.kind = .audio
            var twin = AVIStream()
            twin.kind = .audio
            AVIHeaderList.readFormat(typeSpecific, into: &twin)
            stream.audio = twin.audio
            stream.extraData = twin.extraData
            if correction == .audioSpread { stream.spread = Self.spread(correctionData) }
        case .videoMedia:
            stream.kind = .video
            var twin = AVIStream()
            twin.kind = .video
            let bitmap = Data(typeSpecific.dropFirst(11))
            AVIHeaderList.readFormat(bitmap, into: &twin)
            stream.video = twin.video
            // The configuration is inside the header's own size, past its first 40 bytes, where an
            // AVI's comes after it: WMV3's sequence header, MPEG-4's VOL.
            let stated = Int(RIFFBytes.uint32(bitmap, at: 0))
            stream.extraData = stated > 40 ? Data(bitmap.dropFirst(40).prefix(stated - 40)) : Data()
        default:
            stream.kind = .other
        }
        streams.removeAll { $0.number == stream.number }
        streams.append(stream)
    }

    /// The audio spread's span and lengths, where they call for unscrambling: a span over 1, a chunk
    /// that is not empty, and a packet of two chunks or more that is a whole number of them.
    private static func spread(_ data: Data) -> ASFStream.Spread? {
        guard data.count >= 5 else { return nil }
        let span = Int(data[data.startIndex])
        let packet = Int(RIFFBytes.uint16(data, at: 1))
        let chunk = Int(RIFFBytes.uint16(data, at: 3))
        guard span > 1, chunk > 0, packet / chunk > 1, packet % chunk == 0 else { return nil }
        return ASFStream.Spread(span: span, packetLength: packet, chunkLength: chunk)
    }

    /// The header extension: a reserved GUID and 16 bits, the data's size, then objects.
    private mutating func readExtension(_ body: Data) {
        guard body.count >= 22 else { return }
        let size = Int(RIFFBytes.uint32(body, at: 18))
        let inner = Data(body.dropFirst(22).prefix(size))
        var offset = 0
        while offset + 24 <= inner.count {
            let id = ASFGUID(inner, at: offset)
            let length = RIFFBytes.uint64(inner, at: offset + 16)
            guard length >= 24, length <= UInt64(inner.count - offset) else { break }
            read(
                id,
                body: Data(
                    inner[
                        (inner.startIndex + offset + 24)..<(inner.startIndex + offset + Int(length))
                    ]
                )
            )
            offset += Int(length)
        }
    }

    private mutating func readExtendedStream(_ body: Data) {
        guard body.count >= 64 else { return }
        let number = Int(RIFFBytes.uint16(body, at: 48))
        let nameCount = Int(RIFFBytes.uint16(body, at: 60))
        let extensionCount = Int(RIFFBytes.uint16(body, at: 62))
        var offset = 64
        for _ in 0..<nameCount {
            guard offset + 4 <= body.count else { return }
            offset += 4 + Int(RIFFBytes.uint16(body, at: offset + 2))
        }
        var extensions: [ASFStream.PayloadExtension] = []
        for _ in 0..<extensionCount {
            guard offset + 22 <= body.count else { break }
            let size = Int(RIFFBytes.uint16(body, at: offset + 16))
            extensions.append(
                .init(id: ASFGUID(body, at: offset), size: size == 0xFFFF ? nil : size)
            )
            offset += 22 + Int(RIFFBytes.uint32(body, at: offset + 18))
        }
        extended[number] = ExtendedProperties(
            languageIndex: Int(RIFFBytes.uint16(body, at: 50)),
            averageFrameTime: RIFFBytes.uint64(body, at: 52),
            payloadExtensions: extensions
        )
        // A stream properties object may close it.
        if offset + 24 <= body.count, ASFGUID(body, at: offset) == .streamProperties {
            let length = Int(clamping: RIFFBytes.uint64(body, at: offset + 16))
            if length >= 24, length <= body.count - offset {
                readStream(Data(body.dropFirst(offset + 24).prefix(length - 24)))
            }
        }
    }

    /// The metadata object or library: records naming a stream, of which `AspectRatioX` and `Y` are
    /// read.
    private mutating func readMetadata(_ body: Data) {
        guard body.count >= 2 else { return }
        var offset = 2
        for _ in 0..<Int(RIFFBytes.uint16(body, at: 0)) {
            guard offset + 12 <= body.count else { return }
            let stream = Int(RIFFBytes.uint16(body, at: offset + 2))
            let nameLength = Int(RIFFBytes.uint16(body, at: offset + 4))
            let type = RIFFBytes.uint16(body, at: offset + 6)
            let valueLength = Int(RIFFBytes.uint32(body, at: offset + 8))
            let name = Self.text(body, at: offset + 12, length: nameLength)
            let valueAt = offset + 12 + nameLength
            offset = valueAt + valueLength
            guard offset <= body.count, stream < 128 else { continue }
            noteAspect(name, stream: stream, value: Self.number(body, at: valueAt, type: type))
        }
    }

    /// The extended content description: file-wide records, whose `AspectRatioX` and `Y` serve every
    /// picture stream that states none of its own.
    private mutating func readContentDescription(_ body: Data) {
        guard body.count >= 2 else { return }
        var offset = 2
        for _ in 0..<Int(RIFFBytes.uint16(body, at: 0)) {
            guard offset + 2 <= body.count else { return }
            var nameLength = Int(RIFFBytes.uint16(body, at: offset))
            nameLength += nameLength & 1
            let name = Self.text(body, at: offset + 2, length: nameLength)
            offset += 2 + nameLength
            guard offset + 4 <= body.count else { return }
            var type = RIFFBytes.uint16(body, at: offset)
            var valueLength = Int(RIFFBytes.uint16(body, at: offset + 2))
            if type == 0 { valueLength += valueLength & 1 }
            // A Boolean is 32 bits here, 16 in the metadata objects.
            if type == 2 { type = 3 }
            let valueAt = offset + 4
            offset = valueAt + valueLength
            guard offset <= body.count else { return }
            noteAspect(name, stream: 0, value: Self.number(body, at: valueAt, type: type))
        }
    }

    private mutating func noteAspect(_ name: String, stream: Int, value: UInt64?) {
        switch name {
        case "AspectRatioX": aspect[stream, default: (nil, nil)].x = value
        case "AspectRatioY": aspect[stream, default: (nil, nil)].y = value
        default: break
        }
    }

    /// A number of value type `type`: 2 a 16-bit Boolean, 3 a 32-bit, 4 a 64-bit, 5 a 16-bit integer.
    private static func number(_ data: Data, at index: Int, type: UInt16) -> UInt64? {
        switch type {
        case 2, 5: index + 2 <= data.count ? UInt64(RIFFBytes.uint16(data, at: index)) : nil
        case 3: index + 4 <= data.count ? UInt64(RIFFBytes.uint32(data, at: index)) : nil
        case 4: index + 8 <= data.count ? RIFFBytes.uint64(data, at: index) : nil
        default: nil
        }
    }

    private mutating func readLanguages(_ body: Data) {
        guard body.count >= 2 else { return }
        var offset = 2
        for _ in 0..<Int(RIFFBytes.uint16(body, at: 0)) {
            guard offset < body.count else { return }
            let length = Int(body[body.startIndex + offset])
            languages.append(Self.text(body, at: offset + 1, length: length))
            offset += 1 + length
        }
    }

    /// UTF-16 text of `length` bytes at `index`, up to its first NUL.
    private static func text(_ data: Data, at index: Int, length: Int) -> String {
        let start = data.startIndex + index
        guard length > 0, start + length <= data.endIndex else { return "" }
        let string = String(
            data: data[start..<start + length - length % 2],
            encoding: .utf16LittleEndian
        )
        return string.map { String($0.prefix { $0 != "\0" }) } ?? ""
    }
}
