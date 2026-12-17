import Foundation

public enum MP4Error: Error, Equatable, Sendable {
    /// No `moov` box, where a file says what its tracks are.
    case noMovie
}

/// The tracks of an MP4 or a MOV as its own headers describe them (PLAN.md §M45 ▸ Slices 6 and 7).
///
/// AVFoundation plays these files, and this reads only what it does not say: a track's name where a
/// muxer keeps it in the track's handler, and the text tracks' cues, which AVPlayer neither lists nor
/// draws in a file whose tracks are in no alternate group.
///
/// **Opening reads headers alone**, and the sample tables of the text tracks: a few hundred kilobytes
/// of a 27 GB film, wherever its `moov` is. A fragmented file keeps its samples in boxes this does not
/// read, so its text tracks have none.
public struct MP4File: Sendable {
    /// In the file's order.
    public var tracks: [MP4Track]
    /// The movie's length in seconds, from its header.
    public var duration: Double?
    /// When the movie header says it was made, or `nil` where it says nothing (zero).
    public var creationDate: Date?
    /// What the file says of itself in tags (`MP4Metadata`, PLAN.md §M46 ▸ Slice 2).
    public var tags = MediaTags()
    /// The program that wrote the file, as `©too` names it ("Lavf61.7.100").
    public var encoder: String?
    let source: any RandomAccessByteSource

    /// Seconds from QuickTime's epoch, 1904, to 1970's.
    static let epochOffset: Double = 2_082_844_800

    /// `mvhd`'s length in seconds and its creation time: 32-bit fields in version 0, 64-bit in 1. A
    /// length of all ones is unknown, and a creation time of zero says nothing, which is what FFmpeg
    /// writes when told to be reproducible.
    private static func lengthAndCreation(_ header: Data, timescale: UInt32) -> (Double?, Date?) {
        let isLong = MP4Bytes.uint8(header, at: 0) == 1
        let length: UInt64
        let created: UInt64
        if isLong {
            length = MP4Bytes.uint64(header, at: 24)
            created = MP4Bytes.uint64(header, at: 4)
        } else {
            length = UInt64(MP4Bytes.uint32(header, at: 16))
            created = UInt64(MP4Bytes.uint32(header, at: 4))
        }
        let unknown = isLong ? UInt64.max : UInt64(UInt32.max)
        return (
            timescale > 0 && length > 0 && length != unknown ? Double(length) / Double(timescale) : nil,
            created > 0 ? Date(timeIntervalSince1970: Double(created) - epochOffset) : nil
        )
    }

    public init(source: any RandomAccessByteSource) throws {
        self.source = source
        var reader = MP4BoxReader(source: source)
        // Before the walk, which then starts in the same window: nothing more is read.
        let isQuickTime = try Self.isQuickTime(source, with: &reader)
        guard let movie = try reader.boxes(in: 0..<source.length).first(where: { $0.type == "moov" })
        else { throw MP4Error.noMovie }
        let children = try reader.boxes(in: movie.body)
        let header = try children.first { $0.type == "mvhd" }.flatMap { try reader.body($0) } ?? Data(
        )
        let timescale = MP4Bytes.uint32(header, at: MP4Bytes.uint8(header, at: 0) == 1 ? 20 : 12)
        (duration, creationDate) = Self.lengthAndCreation(header, timescale: timescale)
        // Tags a file gets wrong cost the tags, never the film.
        if let metadata = try? MP4Metadata(movie: children, reader: &reader) {
            tags = metadata.tags
            encoder = metadata.encoder
        }
        var tracks: [MP4Track] = []
        var chapterLists: Set<UInt32> = []
        for child in children where child.type == "trak" {
            if let references = try reader.box(["tref"], in: child.body) {
                chapterLists.formUnion(try Self.chapterLists(references, with: &reader))
            }
            if let track = try MP4Track(
                child,
                movieTimescale: timescale,
                isQuickTime: isQuickTime,
                with: &reader
            ) {
                tracks.append(track)
            }
        }
        self.tracks = tracks.filter { !chapterLists.contains($0.id) }
    }

    public func track(id: UInt32) -> MP4Track? {
        tracks.first { $0.id == id }
    }

    /// Whether the file is a QuickTime movie rather than an MP4, as `MediaContainer` tells them apart: an
    /// `ftyp` first naming the brand "qt  ", or no `ftyp` first at all, as an old movie has.
    private static func isQuickTime(
        _ source: any RandomAccessByteSource,
        with reader: inout MP4BoxReader
    ) throws -> Bool {
        let head = try reader.prefix(of: MP4Box(type: "", body: 0..<source.length), count: 12)
        guard MP4Bytes.fourCC(head, at: 4) == "ftyp" else { return true }
        return MP4Bytes.fourCC(head, at: 8) == "qt  "
    }

    /// The tracks `references`' `chap` box names: a chapter list is a text track like any other, and
    /// its titles are not subtitles.
    private static func chapterLists(
        _ references: MP4Box,
        with reader: inout MP4BoxReader
    ) throws -> [UInt32] {
        guard let list = try reader.body(["chap"], in: references.body) else { return [] }
        return stride(from: 0, to: list.count - 3, by: 4).map { MP4Bytes.uint32(list, at: $0) }
    }
}

/// One track of an MP4 or a MOV.
public struct MP4Track: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case picture
        case sound
        case text
        case other
    }

    public let id: UInt32
    public let kind: Kind
    /// The first sample description's type, `avc1` or `tx3g`.
    public let format: String
    /// A BCP 47 tag or an ISO 639-2 code, or `nil` where the file gives neither. A QuickTime movie's
    /// Macintosh language number, as old movies and FFmpeg's MOVs write, is given as the tag it stands
    /// for (`MP4Track.macintoshLanguage`).
    public var language: String?
    /// The name the file gives the track: its own, as FFmpeg writes a title, or its handler's, where
    /// four films on Oleg's share keep "Dub", "Forced" and "SDH". A name a muxer gives every track is
    /// none (`MP4Track.isMuxersName`).
    public let name: String?
    /// Whether it plays unless another of its group is picked. A file whose tracks are in no group has
    /// this set on every one.
    public let isEnabled: Bool
    /// The tracks sharing a number other than 0 are alternatives, one playing at a time.
    public let alternateGroup: UInt16
    /// Whether every line of it is for a viewer who hears the rest (signs, a foreign tongue), as the
    /// track itself says: a `tx3g` track's display flags, or the role FFmpeg gives it (`kind`).
    public let isForced: Bool
    /// How many channels a sound has, where its description counts more than two. `nil` for every other
    /// count, which is what muxers write for any number of channels.
    ///
    /// AVFoundation goes by the codec's own box instead, and three of four films on Oleg's share carry 7.1
    /// E-AC-3 marked `ac-3` with that box empty, which it takes for stereo (probed 2026-12-12).
    public let channels: Int?
    /// The text's samples; empty for every other kind.
    let samples: MP4SampleTable
    /// What the track says of its picture or its sound (PLAN.md §M46 ▸ Slice 1).
    public let shape: MP4TrackShape

    /// `tx3g`'s display flag for a track whose every sample is forced.
    private static let allSamplesForced: UInt32 = 0x8000_0000

    /// `box`, a `trak`, or `nil` for one with no header or no media.
    init?(
        _ box: MP4Box,
        movieTimescale: UInt32,
        isQuickTime: Bool,
        with reader: inout MP4BoxReader
    ) throws {
        guard let header = try reader.body(["tkhd"], in: box.body),
              let media = try reader.box(["mdia"], in: box.body),
              let handler = try reader.body(["hdlr"], in: media.body)
        else { return nil }
        let isLong = MP4Bytes.uint8(header, at: 0) == 1
        id = MP4Bytes.uint32(header, at: isLong ? 20 : 12)
        isEnabled = MP4Bytes.uint8(header, at: 3) & 1 != 0
        alternateGroup = MP4Bytes.uint16(header, at: isLong ? 46 : 34)
        kind = switch MP4Bytes.fourCC(handler, at: 8) {
        case "vide": .picture
        case "soun": .sound
        case "text", "sbtl", "subt": .text
        default: .other
        }
        let mediaHeader = try reader.body(["mdhd"], in: media.body) ?? Data()
        let tag = try reader.body(["elng"], in: media.body).flatMap { Self.string($0, from: 4) }
        language = tag ?? Self.languageCode(mediaHeader, isQuickTime: isQuickTime)
        let ownName = try reader.body(["udta", "name"], in: box.body).flatMap { Self.string(
            $0,
            from: 0
        ) }
        name = ownName ?? Self.handlerName(handler)
        let table = try reader.box(["minf", "stbl"], in: media.body)?.body
        let descriptions = try table.flatMap { try reader.body(["stsd"], in: $0) } ?? Data()
        // The box's version and flags, its count, then the first entry's size and type.
        format = MP4Bytes.fourCC(descriptions, at: 12)
        channels = kind == .sound ? Self.channelCount(descriptions) : nil
        let role = try reader.body(["udta", "kind"], in: box.body).map(Self.role)
        // `tx3g`'s flags follow the entry's six reserved bytes and its data reference.
        let flags = format == "tx3g" ? MP4Bytes.uint32(descriptions, at: 24) : 0
        isForced = flags & Self.allSamplesForced != 0 || role == "forced-subtitle"
        shape = try MP4TrackShape(
            box,
            header: header,
            media: media,
            descriptions: descriptions,
            kind: kind,
            with: &reader
        )
        guard kind == .text, let table else {
            samples = .empty
            return
        }
        let edits = try reader.body(["edts", "elst"], in: box.body)
        samples = try MP4SampleTable(
            in: table,
            mediaHeader: mediaHeader,
            edits: edits,
            movieTimescale: movieTimescale,
            with: &reader
        )
    }

    /// The channels the first sound description counts, above two. QuickTime's version 2 always says
    /// three there, and keeps the count elsewhere.
    private static func channelCount(_ descriptions: Data) -> Int? {
        let count = Int(MP4Bytes.uint16(descriptions, at: 32))
        return count > 2 && MP4Bytes.uint16(descriptions, at: 24) < 2 ? count : nil
    }

    // MARK: - Names and languages

    /// The handler's name: a C string in an MP4, a counted one in a MOV, and some muxers write the one
    /// into the other, so a first byte that counts what follows is taken as the count.
    private static func handlerName(_ handler: Data) -> String? {
        let raw = handler.dropFirst(24)
        guard let first = raw.first else { return nil }
        let counted = Int(first) > 0 && Int(first) == raw.count - 1
        guard let name = string(Data(raw), from: counted ? 1 : 0), !isMuxersName(name) else { return nil }
        return name
    }

    /// Whether a handler's name is one its muxer gives every track: "SoundHandler", "L-SMASH Audio
    /// Handler" and "Mainconcept MP4 Sound Media Handler", or AVFoundation's "Core Media Audio", the
    /// names of 40 of the 112 sounds read on this Mac and its shares (2026-12-12).
    static func isMuxersName(_ name: String) -> Bool {
        name.range(of: "handler", options: .caseInsensitive) != nil || name.hasPrefix("Core Media")
    }

    /// The text from `start` to its first NUL, trimmed, or `nil` for none.
    private static func string(_ data: Data, from start: Int) -> String? {
        let bytes = data.dropFirst(start).prefix { $0 != 0 }
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return text.isEmpty ? nil : text
    }

    /// The value of a `kind` box, "forced-subtitle": the box's version and flags, the scheme's URI,
    /// then the value, each ending in a NUL.
    private static func role(_ kind: Data) -> String? {
        let scheme = kind.dropFirst(4).prefix { $0 != 0 }
        return string(kind, from: 4 + scheme.count + 1)
    }

    /// The media header's language: three letters of five bits each, less 0x60, or in a QuickTime movie a
    /// number below 0x400, a Macintosh language. 0x7FFF is none.
    ///
    /// AVFoundation names a Macintosh number in a QuickTime movie alone. In an MP4 it reads 0 as "und",
    /// and three camera films on this Mac (`mp41`) and FFmpeg's MP4 chapter lists leave the field 0, unset,
    /// where FFmpeg calls it English (probed 2026-12-17, docs/NOTES.md ▸ FFmpeg and VLC).
    private static func languageCode(_ header: Data, isQuickTime: Bool) -> String? {
        let code = MP4Bytes.uint16(header, at: MP4Bytes.uint8(header, at: 0) == 1 ? 32 : 20)
        if code < 0x400 { return isQuickTime ? macintoshLanguage(code) : nil }
        let letters = [10, 5, 0].map { UInt8((code >> $0) & 0x1F) + 0x60 }
        guard letters.allSatisfy({ (0x61...0x7A).contains($0) }) else { return nil }
        return String(letters.map { Character(Unicode.Scalar($0)) })
    }

    /// The tag a Macintosh language number stands for, as Core Foundation gives it: "en" for 0, "ru" for
    /// 32, "zh-Hant" for 19. `nil` for a number no language has, 95 to 127 and past 151.
    ///
    /// AVFoundation's own names for a QuickTime movie's numbers are these, as ISO 639-2/T codes (`ell`),
    /// with Core Foundation's tag where a script tells two apart (`zh-Hans`, `az-Cyrl`). Its code for 151,
    /// Nynorsk, is `non`, Old Norse, which Core Foundation gives as "nn" (probed 2026-12-17).
    static func macintoshLanguage(_ code: UInt16) -> String? {
        guard code < 0x400 else { return nil }
        // -1 is no region. Region 0 is the United States, which made 32 "en_US".
        return CFLocaleCreateCanonicalLocaleIdentifierFromScriptManagerCodes(nil, Int16(code), -1)
            .map { $0.rawValue as String }
    }
}
