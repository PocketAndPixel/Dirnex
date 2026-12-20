import Foundation

/// A film's tracks edited in its `moov` (PLAN.md §M46 ▸ Slice 7): whether each is enabled, its language and
/// its name, each where the file keeps it.
///
/// - **Enabled** is the first flag of the track's header, `tkhd`: one bit, which AVFoundation and FFmpeg
///   both read (FFmpeg as the `default` disposition).
/// - **The language** is the media header's three letters, `mdhd`, ISO 639-2/T packed in 15 bits, which
///   FFmpeg reads alone, and an `elng` box beside it with the BCP 47 tag, which AVFoundation reads first.
///   The tag goes into an `elng` the track has, and into a new one only where the three letters do not
///   say all of it ("fr-CA"). A QuickTime movie's Macintosh number gives way to the three letters, which
///   QuickTime reads from 0x400 up, and is kept while the language is not changed.
/// - **The name** goes where the reader found it: the track's own `udta/name`, as FFmpeg writes a title,
///   or its handler's name, as GPAC writes "Dub" and "SDH" on the share, kept a C string in an MP4 and a
///   counted one in a MOV. A track that shows no name gets a `udta/name`, as does a name a muxer gives
///   every track ("SoundHandler"), which the reader would not show from the handler.
extension MP4Edit {
    /// The `trak` whose header numbers it `id`.
    func trak(id: UInt32) throws(MP4FilmEditRefusal) -> Box {
        let found = children(of: nil).first { trak in
            guard trak.type == "trak", let header = child("tkhd", of: trak) else { return false }
            let isLong = bytes[header.bodyStart] == 1
            return be32(at: header.bodyStart + (isLong ? 20 : 12)) == id
        }
        guard let found else { throw .tracksDiffer }
        return found
    }

    /// The first box of `type` inside `box`.
    func child(_ type: String, of box: Box) -> Box? {
        children(of: box).first { $0.type == type }
    }

    /// Writes whatever of `track` differs from `before`, the track as the file has it.
    mutating func edit(_ track: MP4FilmMetadata.Track, from before: MP4FilmMetadata.Track) throws {
        if track.isEnabled != before.isEnabled { try setEnabled(track.isEnabled, track: track.id) }
        if track.language != before.language, let language = track.language {
            try setLanguage(language, track: track.id)
        }
        if track.name != before.name { try setName(track.name, track: track.id) }
    }

    // MARK: - Enabled

    mutating func setEnabled(_ isEnabled: Bool, track id: UInt32) throws {
        guard let header = try child("tkhd", of: trak(id: id)), header.end - header.bodyStart >= 4 else {
            throw MP4FilmEditRefusal.unusualLayout
        }
        let flags = header.bodyStart + 3
        bytes[flags] = isEnabled ? bytes[flags] | 1 : bytes[flags] & ~1
    }

    // MARK: - Language

    /// Gives the track the language `tag`, a BCP 47 tag as `MP4FilmMetadata` spells one.
    mutating func setLanguage(_ tag: String, track id: UInt32) throws {
        let track = try trak(id: id)
        guard let media = child("mdia", of: track), let header = child("mdhd", of: media) else {
            throw MP4FilmEditRefusal.unusualLayout
        }
        let at = header.bodyStart + (bytes[header.bodyStart] == 1 ? 32 : 20)
        guard at + 2 <= header.end else { throw MP4FilmEditRefusal.unusualLayout }
        let packed = Self.packedLanguage(tag)
        bytes[at] = UInt8(packed >> 8)
        bytes[at + 1] = UInt8(packed & 0xFF)
        if let existing = child("elng", of: media) {
            let text = Self.cString(Array(tag.utf8), filling: existing.end - existing.bodyStart - 4)
            try splice(
                existing.bodyStart + 4..<existing.end,
                with: text,
                ancestors: [root, track, media, existing]
            )
        } else if !MatroskaLanguage.legacyCodeHolds(tag) {
            let extended = Self.box("elng", [0, 0, 0, 0] + Array(tag.utf8) + [0]).bytes
            try splice(header.end..<header.end, with: extended, ancestors: [root, track, media])
        }
    }

    /// `text` as a C string, filled with NULs to `length` where it is shorter: a reader stops at the first,
    /// and a field that keeps its length keeps the whole `moov`'s, which in a film whose `moov` comes first
    /// with no room is the difference between a patch and moving it to the end.
    static func cString(_ text: [UInt8], filling length: Int) -> [UInt8] {
        text + [UInt8](repeating: 0, count: max(1, length - text.count))
    }

    /// `tag`'s ISO 639-2/T code in `mdhd`'s 15 bits, five to a letter less 0x60: "fra" for "fr-CA", and
    /// "und" for a tag with no code.
    static func packedLanguage(_ tag: String) -> UInt16 {
        let bibliographic = MatroskaLanguage.legacyCode(for: tag)
        let code = MatroskaLanguage.terminologyCodes[bibliographic] ?? bibliographic
        let letters = Array(code.utf8)
        guard letters.count == 3, letters.allSatisfy({ (0x61...0x7A).contains($0) }) else { return 0x55C4 }
        return letters.reduce(0) { $0 << 5 | UInt16($1 - 0x60) }
    }

    // MARK: - Name

    /// Gives the track the name `name`, or none for `nil`.
    mutating func setName(_ name: String?, track id: UInt32) throws {
        guard let name else {
            try clearName(track: id)
            return
        }
        let track = try trak(id: id)
        if let userData = child("udta", of: track), let own = child("name", of: userData) {
            // FFmpeg writes the name bare; a writer that ended it in a NUL keeps one.
            let ending: [UInt8] = own.end > own.bodyStart && bytes[own.end - 1] == 0 ? [0] : []
            try splice(
                own.bodyStart..<own.end,
                with: Array(name.utf8) + ending,
                ancestors: [root, track, userData, own]
            )
            return
        }
        if let shown = shownHandlerName(of: track), !MP4Track.isMuxersName(name) {
            let text = Array(name.utf8)
            if shown.counted, text.count > 255 { throw MP4FilmEditRefusal.textTooLong }
            let field = shown.handler.bodyStart + Self.handlerNameOffset..<shown.handler.end
            try splice(
                field,
                with: shown.counted ? [UInt8(text.count)] + text : Self.cString(
                    text,
                    filling: field.count
                ),
                ancestors: [root, track, shown.media, shown.handler]
            )
            return
        }
        let own = Self.box("name", Array(name.utf8)).bytes
        if let userData = child("udta", of: track) {
            let at = children(of: userData).last?.end ?? userData.bodyStart
            try splice(at..<at, with: own, ancestors: [root, track, userData])
        } else {
            let at = children(of: track).last?.end ?? track.end
            try splice(at..<at, with: Self.box("udta", own).bytes, ancestors: [root, track])
        }
    }

    /// Takes the track's name away: its own `udta/name`, and its handler's name where the reader would
    /// show that instead.
    private mutating func clearName(track id: UInt32) throws {
        var track = try trak(id: id)
        if let userData = child("udta", of: track), let own = child("name", of: userData) {
            try splice(own.start..<own.end, with: [], ancestors: [root, track, userData])
            track = try trak(id: id)
        }
        if let shown = shownHandlerName(of: track) {
            // NULs are an empty name in either form: an empty C string, or a count of nothing, which a
            // reader of a counted name takes for none rather than counting it.
            let field = shown.handler.bodyStart + Self.handlerNameOffset..<shown.handler.end
            try splice(
                field,
                with: Self.cString([], filling: field.count),
                ancestors: [root, track, shown.media, shown.handler]
            )
        }
    }

    /// Where the name starts in `hdlr`'s body: past its version and flags, a predefined field, the handler
    /// type and twelve reserved bytes.
    static let handlerNameOffset = 24

    /// A track's handler whose name is one the reader shows.
    private struct HandlerName {
        let media: Box
        let handler: Box
        /// Whether the name is counted, as a MOV's is, rather than a C string.
        let counted: Bool
    }

    /// The track's `mdia` and `hdlr` where the handler's name is one the reader shows, read as `MP4Track`
    /// reads it.
    private func shownHandlerName(of track: Box) -> HandlerName? {
        guard let media = child("mdia", of: track), let handler = child("hdlr", of: media),
              handler.end > handler.bodyStart + Self.handlerNameOffset
        else { return nil }
        let raw = bytes[(handler.bodyStart + Self.handlerNameOffset)..<handler.end]
        let first = Int(raw[raw.startIndex])
        let counted = first > 0 && first == raw.count - 1
        // swiftlint:disable:next optional_data_string_conversion
        let text = String(decoding: raw.dropFirst(counted ? 1 : 0).prefix { $0 != 0 }, as: UTF8.self)
        guard let shown = MP4FilmMetadata.text(text), !MP4Track.isMuxersName(shown) else { return nil }
        return HandlerName(media: media, handler: handler, counted: counted)
    }
}
