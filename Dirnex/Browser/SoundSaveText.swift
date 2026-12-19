import DirnexCore
import Foundation

/// What Get Info says when a song's tags did not save (PLAN.md §M46 ▸ Slice 6). The sentences a film's
/// save already has for the same failures are the film's (``FilmSaveText``).
enum SoundSaveText {
    /// The sentence for `failure`, for the song called `name`.
    static func sentence(for failure: SoundMetadataSave.Failure, name: String) -> String {
        switch failure {
        case .changedSinceRead:
            FilmSaveText.sentence(for: .changedSinceRead, name: name) ?? ""
        case .unreadable:
            String(
                localized: "“\(name)” can no longer be read as a song.",
                comment: "A song's tags were not saved: the file no longer reads as FLAC, MP3 or M4A. %@ is its name."
            )
        case let .refused(refusal):
            sentence(for: refusal)
        case .heldByAnotherApp:
            FilmSaveText.sentence(for: .heldByAnotherApp, name: name) ?? ""
        case .notReadBack:
            FilmSaveText.sentence(for: .notReadBack, name: name) ?? ""
        case let .failed(error):
            VFSErrorText.sentence(for: error)
        }
    }

    /// Why an edit cannot be written to this song at all. Nothing was written.
    static func sentence(for refusal: SoundEditRefusal) -> String {
        switch refusal {
        case .countWithoutNumber:
            String(
                localized: "A track or a disc count needs its number: this song’s tags keep a count only after one.",
                comment: "A song's tags were not saved: a track or disc count was given with no number (ID3, MP4)."
            )
        case .numberTooLarge:
            String(
                localized: "An M4A song keeps a track or a disc number up to 65,535.",
                comment: "A song's tags were not saved: a track or disc number past what an M4A file holds."
            )
        case .textTooLong:
            String(
                localized: "A tag is too long to write: each is kept to 64 KB.",
                comment: "A song's tags were not saved: a title, comment or other value over 64 KB."
            )
        case .unusualTagName:
            String(
                localized: "An added or renamed tag has a name this song can’t keep it under.",
                comment: "A song's tags were not saved: a tag's new name is one the file's tags cannot hold."
            )
        case .unusualTag:
            String(
                localized: "The song keeps its tags in a form Dirnex doesn’t write, so they are left as they are.",
                comment: "A song's tags were not saved: an old ID3v2.2 tag, or MP4 tags kept as a film's are."
            )
        case .unusualLayout:
            String(
                localized: "The song’s file is laid out in a way Dirnex doesn’t change, such as in fragments.",
                comment: "A song's tags were not saved: a fragmented MP4, or one whose sizes cannot grow."
            )
        case .tooLargeToWriteWhole:
            String(
                localized: """
                The change doesn’t fit in the room the song keeps for its tags, and the file is too large \
                to write again whole.
                """,
                comment: "A song's tags were not saved: the edit needs the whole file written, and it is over 1 GB."
            )
        }
    }
}
