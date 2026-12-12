import Foundation

/// An ASF file — a `.wmv`, a `.wma` or an `.asf` — read as far as its data object (PLAN.md §M44 ▸
/// Slice 1), with its simple index read when asked for (docs/WINDOWS-MEDIA.md ▸ ASF).
///
/// ASF is a run of objects: a header object holding the file's and the streams' properties, a data
/// object holding packets of one size, each carrying pieces of the streams' objects (a picture, a few
/// hundred milliseconds of sound), and a simple index naming, for each second, the packet a seek starts
/// at.
///
/// **Opening reads the header object and the data object's own header**, 5 KiB for the WMV sample, and
/// notes where the packets are.
public struct ASFFile: Sendable {
    public let properties: ASFFileProperties
    public let streams: [ASFStream]
    /// Where the first packet starts.
    public let firstPacketOffset: UInt64
    /// Where the packets end: the data object's end, or the file's when the data object does not say
    /// or the file is cut short.
    public let packetsEnd: UInt64
    /// Where the data object ends as it states it, for the objects after it; `nil` for a broadcast.
    let dataObjectEnd: UInt64?
    let source: any RandomAccessByteSource

    /// The most of a header this reader walks.
    static let headerLimit: UInt64 = 16 * 1024 * 1024

    public init(source: any RandomAccessByteSource) throws {
        self.source = source
        let start = try source.read(at: 0, count: 30)
        guard start.count == 30, ASFGUID(start, at: 0) == .header else { throw ASFError.notASF }
        var objects = ASFHeaderObjects()
        var offset: UInt64 = 30
        var dataObject: (offset: UInt64, size: UInt64)?
        while dataObject == nil {
            guard offset <= Self.headerLimit else { throw ASFError.malformed(offset: offset) }
            let head = try source.read(at: offset, count: 24)
            guard head.count == 24 else { throw ASFError.truncated }
            let id = ASFGUID(head, at: 0)
            let size = RIFFBytes.uint64(head, at: 16)
            if id == .data {
                dataObject = (offset, size)
                break
            }
            guard size >= 24, size <= Self.headerLimit else { throw ASFError.malformed(
                offset: offset
            ) }
            objects.read(id, body: try source.read(at: offset + 24, count: Int(size) - 24))
            offset += size
        }
        guard let dataObject, let properties = objects.properties,
              dataObject.offset + 50 <= source.length
        else { throw ASFError.truncated }
        self.properties = properties
        streams = objects.finishedStreams()
        firstPacketOffset = dataObject.offset + 50
        let stated = !properties.isBroadcast && dataObject.size >= 100
            ? dataObject.offset.addingReportingOverflow(dataObject.size) : nil
        dataObjectEnd = stated.flatMap { $0.overflow ? nil : $0.partialValue }
        packetsEnd = min(dataObjectEnd ?? source.length, source.length)
    }

    /// The bytes a packet takes: the file's largest packet size.
    public var packetSize: Int { Int(properties.maximumPacketSize) }

    /// The milliseconds every presentation time runs ahead, in nanoseconds.
    public var prerollNanoseconds: Int64 { Int64(properties.preroll) * 1_000_000 }

    public func stream(number: Int) -> ASFStream? {
        streams.first { $0.number == number }
    }

    /// The length in seconds: the play duration less the preroll, for a file that is not a broadcast and
    /// whose size is within a twentieth of the size it states, as FFmpeg takes it. A file cut short
    /// has none.
    public var durationSeconds: Double? {
        guard !properties.isBroadcast else { return nil }
        let actual = source.length
        let stated = properties.fileSize
        if actual > 0, stated > 0 {
            let difference = actual > stated ? actual - stated : stated - actual
            guard difference < min(actual, stated) / 20 else { return nil }
        }
        let seconds = Double(properties.playDuration) / 10_000_000 - Double(properties.preroll) / 1000
        return seconds > 0 ? seconds : nil
    }

    /// The simple index after the data object, found by walking the objects there, or `nil` when the
    /// file has none or it cannot be read.
    public func simpleIndex() throws -> ASFSimpleIndex? {
        guard var offset = dataObjectEnd else { return nil }
        while offset + 24 <= source.length {
            let head = try source.read(at: offset, count: 24)
            guard head.count == 24 else { return nil }
            let size = RIFFBytes.uint64(head, at: 16)
            guard size >= 24 else { return nil }
            if ASFGUID(head, at: 0) == .simpleIndex {
                guard size >= 56, size - 24 <= Self.headerLimit else { return nil }
                return ASFSimpleIndex(try source.read(at: offset + 24, count: Int(size) - 24))
            }
            let next = offset.addingReportingOverflow(size)
            guard !next.overflow else { return nil }
            offset = next.partialValue
        }
        return nil
    }
}

/// The simple index: for each interval of the file's time, the packet where a seek to it starts.
public struct ASFSimpleIndex: Equatable, Sendable {
    public struct Entry: Equatable, Sendable {
        public let packet: UInt32
        public let packetCount: UInt16
    }

    /// The time between entries, in 100 ns.
    public let interval: UInt64
    public let entries: [Entry]

    init(_ body: Data) {
        interval = RIFFBytes.uint64(body, at: 16)
        let stated = Int(RIFFBytes.uint32(body, at: 28))
        let count = min(stated, max(0, (body.count - 32) / 6))
        entries = (0..<count).map { index in
            Entry(
                packet: RIFFBytes.uint32(body, at: 32 + index * 6),
                packetCount: RIFFBytes.uint16(body, at: 36 + index * 6)
            )
        }
    }

    /// The packet a seek to `nanoseconds` starts at: the entry for that time with the preroll added,
    /// or the last entry past the end. `nil` for an index of one entry or none, or no interval, which
    /// FFmpeg does not use either.
    public func packet(at nanoseconds: Int64, prerollNanoseconds: Int64) -> UInt32? {
        guard entries.count > 1, interval > 0 else { return nil }
        let ticks = UInt64(max(0, nanoseconds &+ prerollNanoseconds)) / 100
        let index = min(Int(clamping: ticks / interval), entries.count - 1)
        return entries[index].packet
    }
}
