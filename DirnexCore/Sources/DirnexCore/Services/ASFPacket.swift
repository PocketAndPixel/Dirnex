import Foundation

/// One piece of a stream's object, as a data packet carries it (docs/WINDOWS-MEDIA.md ▸ Data
/// packets). A compressed payload's objects come out as pieces of their own, each a whole object.
struct ASFPayload: Equatable, Sendable {
    let stream: Int
    let isKeyframe: Bool
    let objectNumber: UInt32
    /// Where the piece goes in its object.
    let offset: UInt32
    let objectSize: UInt32
    /// The object's presentation time in milliseconds, preroll included.
    let time: UInt32
    /// How long the object lasts in milliseconds, from the sample duration extension.
    let duration: UInt16?
    /// The piece's bytes in the packet's, cut short where the file ends.
    let data: Range<Int>
}

/// One data packet read: its payloads, and how many bytes it takes in the file.
struct ASFPacket: Equatable, Sendable {
    let payloads: [ASFPayload]
    /// The bytes from this packet's start to the next one's.
    let length: Int

    /// The packet at the start of `bytes`, which may be cut short where the file ends, or `nil` when its
    /// header is broken, as FFmpeg refuses one (docs/WINDOWS-MEDIA.md ▸ Data packets). A payload whose
    /// header is broken ends the packet with the payloads before it.
    ///
    /// `packetSize` is the length when the packet states none, `minimumSize` the least it takes, and
    /// `extensions` each stream's payload extensions, which its replicated data carries in order.
    init?(
        _ bytes: Data,
        packetSize: Int,
        minimumSize: Int,
        extensions: [Int: [ASFStream.PayloadExtension]]
    ) {
        var reader = ASFFieldReader(bytes)
        guard let parsed = try? Self.header(&reader, packetSize: packetSize) else { return nil }
        length = max(parsed.length, minimumSize)
        var payloads: [ASFPayload] = []
        var room = parsed.length - parsed.padding - reader.position
        var padding = parsed.padding
        for _ in 0..<parsed.count {
            // FFmpeg's smallest payload header: anything less is the packet's slack.
            guard room >= 6, let read = try? Self.payload(
                &reader,
                packet: parsed,
                room: &room,
                padding: &padding,
                extensions: extensions
            ) else { break }
            payloads += read
        }
        self.payloads = payloads
    }

    private struct Header {
        let length: Int
        let padding: Int
        let count: Int
        let isMultiple: Bool
        let payloadLengthType: UInt8
        let property: UInt8
    }

    private static func header(_ reader: inout ASFFieldReader, packetSize: Int) throws -> Header {
        var flags = try reader.byte()
        // Error correction flags: the length of the data after them, there when bits 5 and 6 are clear.
        if flags & 0x80 != 0 {
            if flags & 0x60 == 0 { try reader.skip(Int(flags & 0x0F)) }
            flags = try reader.byte()
        }
        let property = try reader.byte()
        let length = try reader.sized(flags >> 5, absent: UInt32(clamping: packetSize))
        _ = try reader.sized(flags >> 1, absent: 0)
        let padding = try reader.sized(flags >> 3, absent: 0)
        try reader.skip(6) // send time and duration
        let isMultiple = flags & 1 != 0
        var count = 1
        var payloadLengthType: UInt8 = 0
        if isMultiple {
            let payloadFlags = try reader.byte()
            count = Int(payloadFlags & 0x3F)
            payloadLengthType = payloadFlags >> 6
        }
        guard length > 0, length < 1 << 29, padding < length,
              reader.position <= Int(length - padding)
        else { throw ASFFieldReader.Overrun() }
        return Header(
            length: Int(length),
            padding: Int(padding),
            count: count,
            isMultiple: isMultiple,
            payloadLengthType: payloadLengthType,
            property: property
        )
    }

    /// The next payload, as one piece or, compressed, as several whole objects. `room` is the bytes
    /// left for payloads, and a stated length running into the padding takes them from `padding`.
    private static func payload(
        _ reader: inout ASFFieldReader,
        packet: Header,
        room: inout Int,
        padding: inout Int,
        extensions: [Int: [ASFStream.PayloadExtension]]
    ) throws -> [ASFPayload] {
        let start = reader.position
        let streamByte = try reader.byte()
        let property = packet.property
        let head = try PayloadHead(
            stream: Int(streamByte & 0x7F),
            isKeyframe: streamByte & 0x80 != 0,
            objectNumber: reader.sized(property >> 4, absent: 0),
            offset: reader.sized(property >> 2, absent: 0)
        )
        let replicatedSize = try Int(reader.sized(property, absent: 0))
        guard reader.position - start + replicatedSize <= room else { throw ASFFieldReader.Overrun() }
        let replicated = try Replicated(
            &reader,
            size: replicatedSize,
            extensions: extensions[head.stream] ?? []
        )
        var length: Int
        if packet.isMultiple {
            length = try Int(reader.sized(packet.payloadLengthType, absent: 0))
            let used = reader.position - start
            guard used <= room else { throw ASFFieldReader.Overrun() }
            if length > room - used {
                guard length <= room - used + padding else { throw ASFFieldReader.Overrun() }
                let more = length - (room - used)
                room += more
                padding -= more
            }
        } else {
            length = room - (reader.position - start)
        }
        room -= reader.position - start + length
        let data = reader.position..<min(reader.position + length, reader.count)
        reader.position += length
        switch replicated {
        case let .compressed(step):
            return compressed(reader.bytes, data, head: head, step: step)
        case let .object(size, time, duration):
            return [ASFPayload(
                stream: head.stream,
                isKeyframe: head.isKeyframe,
                objectNumber: head.objectNumber,
                offset: head.offset,
                objectSize: size,
                time: time,
                duration: duration,
                data: data
            )]
        case .none:
            return []
        }
    }

    /// What every payload's head says before its replicated data.
    private struct PayloadHead {
        let stream: Int
        let isKeyframe: Bool
        let objectNumber: UInt32
        /// The payload's place in its object, or, compressed, the first object's time in milliseconds.
        let offset: UInt32
    }

    /// A payload's replicated data: its object's size and time, with the sample duration a payload
    /// extension may carry; a compressed payload's step between objects; or nothing, which leaves the
    /// payload nothing to say about its object.
    private enum Replicated {
        case object(size: UInt32, time: UInt32, duration: UInt16?)
        case compressed(step: UInt8)
        case none

        init(
            _ reader: inout ASFFieldReader,
            size: Int,
            extensions: [ASFStream.PayloadExtension]
        ) throws {
            switch size {
            case 8...:
                let end = reader.position + size
                let objectSize = try reader.uint32()
                let time = try reader.uint32()
                guard objectSize < 1 << 24 else { throw ASFFieldReader.Overrun() }
                var duration: UInt16?
                for payloadExtension in extensions {
                    var size = payloadExtension.size ?? 0
                    if payloadExtension.size == nil { size = try Int(reader.uint16()) }
                    guard reader.position + size <= end else { break }
                    if payloadExtension.id == .sampleDuration, size >= 2 {
                        duration = try reader.peekUInt16()
                    }
                    try reader.skip(size)
                }
                reader.position = end
                self = .object(size: objectSize, time: time, duration: duration)
            case 1:
                self = try .compressed(step: reader.byte())
            case 0:
                self = .none
            default:
                throw ASFFieldReader.Overrun()
            }
        }
    }

    /// A compressed payload's objects: each a size byte and that many bytes, timed from the head's
    /// offset on by `step` milliseconds. An object of no bytes is passed over, and one running past
    /// the data ends the run.
    private static func compressed(
        _ bytes: Data,
        _ data: Range<Int>,
        head: PayloadHead,
        step: UInt8
    ) -> [ASFPayload] {
        var payloads: [ASFPayload] = []
        var position = data.lowerBound
        var time = head.offset
        var index: UInt32 = 0
        while position < data.upperBound {
            let size = Int(bytes[bytes.startIndex + position])
            position += 1
            guard position + size <= data.upperBound else { break }
            if size > 0 {
                payloads.append(ASFPayload(
                    stream: head.stream,
                    isKeyframe: head.isKeyframe,
                    objectNumber: head.objectNumber &+ index,
                    offset: 0,
                    objectSize: UInt32(size),
                    time: time,
                    duration: nil,
                    data: position..<position + size
                ))
            }
            position += size
            time &+= UInt32(step)
            index &+= 1
        }
        return payloads
    }
}

/// Little-endian fields read in order from a packet, with a throw where the bytes run out.
struct ASFFieldReader {
    struct Overrun: Error {}

    let bytes: Data
    /// The next field's place, counted from the packet's start.
    var position = 0

    init(_ bytes: Data) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }

    mutating func byte() throws -> UInt8 {
        guard position < bytes.count else { throw Overrun() }
        defer { position += 1 }
        return bytes[bytes.startIndex + position]
    }

    mutating func uint16() throws -> UInt16 {
        guard position + 2 <= bytes.count else { throw Overrun() }
        defer { position += 2 }
        return RIFFBytes.uint16(bytes, at: position)
    }

    func peekUInt16() throws -> UInt16 {
        guard position + 2 <= bytes.count else { throw Overrun() }
        return RIFFBytes.uint16(bytes, at: position)
    }

    mutating func uint32() throws -> UInt32 {
        guard position + 4 <= bytes.count else { throw Overrun() }
        defer { position += 4 }
        return RIFFBytes.uint32(bytes, at: position)
    }

    mutating func skip(_ count: Int) throws {
        guard count >= 0, position + count <= bytes.count else { throw Overrun() }
        position += count
    }

    /// A field of size type `type` (its low two bits): absent, a byte, 16 bits or 32.
    mutating func sized(_ type: UInt8, absent: UInt32) throws -> UInt32 {
        switch type & 3 {
        case 1: UInt32(try byte())
        case 2: UInt32(try uint16())
        case 3: try uint32()
        default: absent
        }
    }
}
