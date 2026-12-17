import DirnexCore
import Foundation

/// What Get Info and the window say when a film's metadata did not save (PLAN.md §M46 ▸ Slices 4 and 7):
/// a Matroska film's write in place at Save and the rewrite the queue ran afterwards, and an MP4's or a
/// MOV's write at Save.
enum FilmSaveText {
    /// The alert's title for the film called `name`: the words Get Info's other failures use.
    static func title(name: String) -> String {
        String(
            localized: "Couldn’t change “\(name)”",
            comment: "Attributes save failure title; %@ is the item name."
        )
    }

    /// The sentence for `failure`, `nil` for a Stop, which the user asked for and needs no telling.
    static func sentence(for failure: MatroskaMetadataSave.Failure, name: String) -> String? {
        switch failure {
        case .changedSinceRead:
            String(
                localized: """
                “\(name)” has changed since Get Info read it. Open Get Info again to change it as it is now.
                """,
                comment: "Film, song or photo edit not saved: the file changed after Get Info read it. %@ is its name."
            )
        case .unreadable:
            String(
                localized: "“\(name)” can no longer be read as a Matroska film.",
                comment: "A film's metadata was not saved: the file no longer reads as Matroska. %@ is its name."
            )
        case let .refused(refusal):
            sentence(for: refusal)
        case .heldByAnotherApp:
            String(
                localized: "Another app has “\(name)” open and didn’t let go of it. Close it there and try again.",
                comment: "Film, song or photo edit not saved: an app with the file open kept it. %@ is its name."
            )
        case .notReadBack:
            String(
                localized: "“\(name)” didn’t read back as changed, so it was put back as it was.",
                comment: "Film, song or photo edit written, read back wrong, and undone. %@ is its name."
            )
        case let .failed(error):
            VFSErrorText.sentence(for: error)
        case .cancelled:
            nil
        }
    }

    /// Why an edit cannot be written to this film at all.
    static func sentence(for refusal: MatroskaEditRefusal) -> String {
        switch refusal {
        case .checksummed:
            String(
                localized: "The film’s header carries a checksum Dirnex can’t work out again, so it is left as it is.",
                comment: "A film's metadata was not saved: a CRC-32 sits where it cannot be recomputed."
            )
        case .tracksDiffer:
            String(
                localized: "The film’s tracks are not the ones Get Info read. Open Get Info again to change them.",
                comment: "A film's metadata was not saved: the edit names tracks the file does not have."
            )
        case .textTooLong:
            String(
                localized: "The title or a track’s name is too long to write.",
                comment: "A film's metadata was not saved: a title or name over 64 KB."
            )
        case .unknownSize:
            String(
                localized: "The film was written as a stream, with sizes left open, so its header can’t be changed.",
                comment: "A film's metadata was not saved: its header has an element of unknown size."
            )
        case .clusterPositions:
            String(
                localized: """
                The film’s parts record where each of them lies, so it can’t be written again with a larger \
                header.
                """,
                comment: "A film's metadata was not saved: its clusters carry Position elements a rewrite would break."
            )
        case .noClusters:
            String(
                localized: "The film holds no picture or sound after its header, so there is nothing to write again.",
                comment: "A film's metadata was not saved: it has no clusters for a rewrite to keep."
            )
        case .malformed:
            String(
                localized: "The film is damaged: a size or a position in it runs past its end.",
                comment: "A film's metadata was not saved: the file is malformed."
            )
        case .unusualLayout:
            String(
                localized: "The film’s header is laid out in an order Dirnex doesn’t write.",
                comment: "A film's metadata was not saved: Info or Tracks after the clusters, or cues before them."
            )
        }
    }

    /// The sentence for an MP4's or a MOV's `failure`: a Matroska film's words where it is the same
    /// failure.
    static func mp4Sentence(for failure: MP4FilmSave.Failure, name: String) -> String {
        switch failure {
        case .changedSinceRead:
            sentence(for: MatroskaMetadataSave.Failure.changedSinceRead, name: name) ?? ""
        case .unreadable:
            String(
                localized: "“\(name)” can no longer be read as an MP4 or a QuickTime film.",
                comment: "A film's metadata was not saved: the file no longer reads as MP4 or MOV. %@ is its name."
            )
        case let .refused(refusal):
            mp4Sentence(for: refusal)
        case .heldByAnotherApp:
            sentence(for: MatroskaMetadataSave.Failure.heldByAnotherApp, name: name) ?? ""
        case .notReadBack:
            sentence(for: MatroskaMetadataSave.Failure.notReadBack, name: name) ?? ""
        case let .failed(error):
            VFSErrorText.sentence(for: error)
        }
    }

    /// Why an edit cannot be written to this MP4 or MOV at all. Nothing was written.
    static func mp4Sentence(for refusal: MP4FilmEditRefusal) -> String {
        switch refusal {
        case .unusualLayout:
            String(
                localized: "The film is written in fragments, or laid out in another way Dirnex doesn’t write.",
                comment: "An MP4's metadata was not saved: a fragmented film, two headers, or bytes past its last box."
            )
        case .textTooLong:
            sentence(for: MatroskaEditRefusal.textTooLong)
        case .notALanguage:
            String(
                localized: "A track’s language is not a language tag, like “en” or “fr-CA”.",
                comment: "A film's metadata was not saved: a track's language is not a BCP 47 tag."
            )
        case .tracksDiffer:
            sentence(for: MatroskaEditRefusal.tracksDiffer)
        }
    }
}
