import Foundation

extension ID3v1Tag {
    /// `bytes`, an ID3v1 tag's 128, with `edited`'s changed fields written in (PLAN.md §M46 ▸ Slice 6), so
    /// the old tag at the end of an MP3 never contradicts the ID3v2 tag at its head: the reader fills a
    /// field from ID3v1 only where ID3v2 says nothing, so a field cleared there has to be cleared here too.
    ///
    /// A text goes in as Latin-1, as the format says, cut to its field; one Latin-1 cannot hold is left
    /// out rather than written as question marks, since the ID3v2 tag holds it whole. The album artist,
    /// the disc and the composer have no place here. A track goes in ID3v1.1's last comment byte, where the
    /// comment fits the 28 bytes that leaves it. A comment the edit changed is cut to them, since ID3v2
    /// holds it whole: a track may be in ID3v1 alone, as two MP3s on the share have it (probed
    /// 2026-12-17). A comment left as it was keeps its 30 bytes, since it may be in ID3v1 alone too.
    static func edited(_ bytes: Data, edited: SoundMetadata, changes: Set<SoundMetadata.Field>) -> Data {
        var tag = [UInt8](bytes)
        guard tag.count == Int(length) else { return bytes }
        let edited = edited.normalized
        func write(_ text: String?, at range: Range<Int>) {
            let encoded = text?.data(using: .isoLatin1).map { [UInt8]($0.prefix(range.count)) } ?? []
            tag.replaceSubrange(
                range,
                with: encoded + [UInt8](repeating: 0, count: range.count - encoded.count)
            )
        }
        if changes.contains(.title) { write(edited.title, at: 3..<33) }
        if changes.contains(.artist) { write(edited.artist, at: 33..<63) }
        if changes.contains(.album) { write(edited.album, at: 63..<93) }
        if changes.contains(.date) {
            let year = edited.date.map { String($0.prefix(4)) }.flatMap { $0.count == 4 && $0.allSatisfy(
                \.isNumber
            ) ? $0 : nil }
            write(year, at: 93..<97)
        }
        if changes.contains(.genre) {
            tag[127] = edited.genre.flatMap(ID3Genre.number).map { UInt8($0) } ?? 0xFF
        }
        let hadTrack = tag[125] == 0 && tag[126] != 0
        var comment: [UInt8] = if changes.contains(.comment) {
            edited.comment.flatMap { $0.data(using: .isoLatin1) }.map { [UInt8]($0) } ?? []
        } else {
            Array(tag[97..<(hadTrack ? 125 : 127)].prefix { $0 != 0 })
        }
        var track = hadTrack ? tag[126] : 0
        if changes.contains(.track) {
            track = edited.trackNumber.flatMap { (1...255).contains($0) ? UInt8($0) : nil } ?? 0
        }
        if track != 0, changes.contains(.comment) { comment = Array(comment.prefix(28)) }
        if track != 0, comment.count <= 28 {
            tag.replaceSubrange(
                97..<125,
                with: comment + [UInt8](repeating: 0, count: 28 - comment.count)
            )
            tag[125] = 0
            tag[126] = track
        } else {
            let kept = Array(comment.prefix(30))
            tag.replaceSubrange(97..<127, with: kept + [UInt8](repeating: 0, count: 30 - kept.count))
        }
        return Data(tag)
    }
}
