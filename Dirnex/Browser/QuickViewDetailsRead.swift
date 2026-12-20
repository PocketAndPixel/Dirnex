import DirnexCore
import Foundation

/// What Quick View's Metadata tab reads off the main thread (PLAN.md §M46 ▸ Slice 12): the very reads Get
/// Info's Video, Audio, Image and PDF tabs make, so the two say the same of a file.
struct QuickViewDetailsRead: Sendable {
    enum Details: Sendable {
        case film(MediaDetails)
        /// A song, with the bytes of the cover the Audio tab shows.
        case sound(MediaDetails, cover: Data?)
        case photo(PhotoDetails)
        case pdf(PDFDetails)
    }

    let details: Details
    /// Whether Get Info changes this file rather than only showing it: a Matroska, WebM, MP4 or MOV film, a
    /// FLAC, MP3 or M4A song, a JPEG, HEIC, PNG or TIFF picture. A PDF, an AVI or a RAW file is shown only.
    /// It names the tab's link.
    let isEditable: Bool
    /// The file's size, which a film's or a song's overall bit rate is worked out from.
    let fileSize: UInt64
    /// The file as it was before the read, so one changed since, by Get Info's Save among others, is read
    /// again rather than shown as it was.
    let witness: ArchiveUndoWitness?

    init(url: URL, kind: FileDetailsKind) throws {
        witness = ArchiveUndoWitness.current(ofFileAt: url.path)
        fileSize = UInt64(max(0, witness?.byteSize ?? 0))
        switch kind {
        case .film:
            let read = try FilmRead(url: url, editable: true)
            details = .film(read.details)
            isEditable = read.editing != nil
        case .sound:
            let read = try SoundRead(url: url, editable: false)
            details = .sound(read.details, cover: read.cover)
            isEditable = SoundMetadataSave.canEdit(fileAt: url.path)
        case .photo:
            let read = try PhotoRead(url: url, editable: true)
            details = .photo(read.details)
            isEditable = read.editing != nil
        case .pdf:
            details = try .pdf(PDFRead(url: url).details)
            isEditable = false
        }
    }
}

/// The rows Quick View's Metadata tab lays a file's details out in, in groups (PLAN.md §M46 ▸ Slice 12).
/// The words are Get Info's own (``FilmDetailsText``, ``SoundDetailsText``, ``PhotoDetailsText``,
/// ``PDFDetailsText``), in the order its tabs show them read-only.
enum QuickViewDetailsText {
    typealias Field = SoundDetailsText.Field

    /// The groups, each a few rows, leaving out a group the file says nothing for.
    static func sections(_ read: QuickViewDetailsRead) -> [[Field]] {
        let sections: [[Field]] = switch read.details {
        case let .film(details):
            [
                FilmDetailsText.formatFields(details, fileSize: read.fileSize)
                    + FilmDetailsText.provenanceFields(details),
                details.tracks.map(track)
            ]
        case let .sound(details, _):
            sound(details, fileSize: read.fileSize)
        case let .photo(details):
            PhotoDetailsText.sections(details)
        case let .pdf(details):
            PDFDetailsText.sections(details)
        }
        return sections.filter { !$0.isEmpty }
    }

    /// A song's tags, then its sound and what wrote it, then the tags with no row of their own under the
    /// names a tagger shows them by.
    private static func sound(_ details: MediaDetails, fileSize: UInt64) -> [[Field]] {
        // A Matroska file's title is its `Info`'s, which the tags leave out.
        var tags = details.tags
        if tags.title == nil { tags.title = details.title }
        var sound = FilmDetailsText.formatFields(details, fileSize: fileSize)
        if let track = details.tracks.first(where: { $0.kind == .audio }) {
            sound.append(
                Field(label: SoundDetailsText.soundLabel, value: SoundDetailsText.sound(track))
            )
        }
        sound += FilmDetailsText.provenanceFields(details, includesTitle: false)
        return [
            SoundDetailsText.fields(tags),
            sound,
            details.tags.other.map { Field(label: $0.name, value: $0.value) }
        ]
    }

    /// A film's track as a row: its kind as the caption, then a line each for its language and name, its
    /// codec and shape, and its depth, rates and flags, as the Video tab's table has them.
    static func track(_ track: MediaTrackDetails) -> Field {
        let named = [FilmDetailsText.language(track), track.name ?? ""]
            .filter { !$0.isEmpty }
            .joined(separator: " — ")
        let lines = [named, FilmDetailsText.summary(track), FilmDetailsText.particulars(track)]
            .filter { !$0.isEmpty }
        return Field(label: FilmDetailsText.kind(track.kind), value: lines.joined(separator: "\n"))
    }
}
