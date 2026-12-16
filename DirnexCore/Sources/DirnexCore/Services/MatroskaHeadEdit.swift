import Foundation

/// Why an edit of a Matroska file cannot be written (PLAN.md §M46 ▸ Slice 4).
public enum MatroskaEditRefusal: Error, Equatable, Sendable {
    /// An element the edit changes carries a `CRC-32` somewhere other than as its first child, or one
    /// not four bytes long, so its sum cannot be worked out again. The 12 of 542 files probed 2026-12-16
    /// that carried one (all FFmpeg's) had it first, in every level-one element, and those are edited.
    case checksummed
    /// The edit names a track the file does not have, or leaves one out.
    case tracksDiffer
    /// A title or a name longer than this reader reads back (64 KiB).
    case textTooLong
    /// The head holds an element of unknown size, which nothing can be placed after.
    case unknownSize
    /// The file's clusters record their own positions (`Position`), which a rewrite would have to fix in
    /// every one of them. None of the 542 probed did.
    case clusterPositions
    /// The file has no cluster, or none after its head, so there is nothing a rewrite could keep.
    case noClusters
    /// The file is not as the reader read it: a size or a position runs past the end.
    case malformed
    /// `Info` or `Tracks` lies after the clusters, or the cues before them, as no file probed had it.
    case unusualLayout
}

/// The edit itself: what changes in `Info` and `Tracks`, element by element (PLAN.md §M46 ▸ Slice 4).
///
/// Only the elements a person changed are touched, and each keeps its place and its width, so a track
/// whose fields did not change is written back as the bytes it had. An element the file left out takes
/// its default, so one set to that default is left out still, and one set to anything else is added at
/// the end of its track.
enum MatroskaHeadEdit {
    static let infoID: UInt32 = 0x1549A966
    static let tracksID: UInt32 = 0x1654AE6B
    static let trackEntryID: UInt32 = 0xAE
    static let titleID: UInt32 = 0x7BA9
    static let trackNumberID: UInt32 = 0xD7
    static let nameID: UInt32 = 0x536E
    static let languageID: UInt32 = 0x22B59C
    static let languageBCP47ID: UInt32 = 0x22B59D
    static let flagDefaultID: UInt32 = 0x88
    static let flagForcedID: UInt32 = 0x55AA
    static let flagHearingImpairedID: UInt32 = 0x55AB
    static let flagCommentaryID: UInt32 = 0x55AF

    /// The longest title or name written: what the reader reads back.
    static let textLimit = 64 * 1024 - 1

    /// Gives `info` the title, or takes it away for `nil`.
    static func setTitle(_ title: String?, in info: inout EBMLNode) throws {
        guard (title?.utf8.count ?? 0) <= textLimit else { throw MatroskaEditRefusal.textTooLong }
        info.setString(titleID, title)
    }

    /// Changes each `TrackEntry` in `tracks` whose fields differ between `original` and `edited`.
    static func edit(
        _ tracks: inout EBMLNode,
        from original: MatroskaMetadata,
        to edited: MatroskaMetadata
    ) throws {
        guard original.tracks.map(\.number) == edited.tracks.map(\.number) else {
            throw MatroskaEditRefusal.tracksDiffer
        }
        for (before, after) in zip(original.tracks, edited.tracks) where before != after {
            guard (after.name?.utf8.count ?? 0) <= textLimit else { throw MatroskaEditRefusal.textTooLong }
            var found = false
            tracks.updateChildren(
                where: { $0.id == trackEntryID && $0.unsigned(trackNumberID) == after.number },
                change: { entry in
                    found = true
                    change(&entry, from: before, to: after)
                }
            )
            guard found else { throw MatroskaEditRefusal.tracksDiffer }
        }
    }

    private static func change(
        _ entry: inout EBMLNode,
        from before: MatroskaMetadata.Track,
        to after: MatroskaMetadata.Track
    ) {
        if before.name != after.name { entry.setString(nameID, after.name) }
        if before.language != after.language { setLanguage(after.language, in: &entry) }
        let flags: [(id: UInt32, flag: KeyPath<MatroskaMetadata.Track, Bool>)] = [
            (flagDefaultID, \.isDefault),
            (flagForcedID, \.isForced),
            (flagCommentaryID, \.isCommentary),
            (flagHearingImpairedID, \.isHearingImpaired)
        ]
        for (id, flag) in flags where before[keyPath: flag] != after[keyPath: flag] {
            // A FlagDefault the file leaves out reads as set, and the others as clear.
            entry.setUnsigned(id, after[keyPath: flag] ? 1 : 0, default: id == flagDefaultID ? 1 : 0)
        }
    }

    /// Writes `tag` in the spellings the track uses. A track with `LanguageBCP47` gets the tag there and
    /// its ISO 639-2 code in `Language`, as mkvmerge writes them both, leaving `Language` out for
    /// English, its default. A track with `Language` alone keeps it alone, unless the code cannot say
    /// the whole tag ("fr-CA"), which then goes in `LanguageBCP47` too.
    static func setLanguage(_ tag: String, in entry: inout EBMLNode) {
        let legacy = MatroskaLanguage.legacyCode(for: tag)
        if entry.hasChild(languageBCP47ID) || !MatroskaLanguage.legacyCodeHolds(tag) {
            entry.setChild(languageBCP47ID, data: Array(tag.utf8))
        }
        if entry.hasChild(languageID) || legacy != "eng" {
            entry.setChild(languageID, data: Array(legacy.utf8))
        }
    }
}
