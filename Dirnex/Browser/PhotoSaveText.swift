import DirnexCore
import Foundation

/// What Get Info says when a photo's metadata did not save (PLAN.md §M46 ▸ Slice 5). The sentences a
/// film's save already has for the same failures are the film's (``FilmSaveText``).
enum PhotoSaveText {
    /// The sentence for `failure`, for the photo called `name`.
    static func sentence(for failure: PhotoMetadataSave.Failure, name: String) -> String {
        switch failure {
        case .changedSinceRead:
            FilmSaveText.sentence(for: .changedSinceRead, name: name) ?? ""
        case .unreadable:
            String(
                localized: "“\(name)” can no longer be read as a picture.",
                comment: "A photo's metadata was not saved: the file no longer reads as a picture. %@ is its name."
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

    /// Why an edit cannot be written to this photo at all. Nothing was written.
    static func sentence(for refusal: PhotoEditRefusal) -> String {
        switch refusal {
        case .unsupportedFormat:
            String(
                localized: "Only a JPEG’s or a HEIC’s details can be changed, and this picture is neither.",
                comment: "A photo's metadata was not saved: the file is not a JPEG or a HEIC."
            )
        case .damagedEXIF:
            String(
                localized: "The picture’s EXIF data is damaged, so it is left as it is.",
                comment: "A photo's metadata was not saved: its EXIF block does not read."
            )
        case .damagedXMP:
            String(
                localized: "The picture’s XMP data is damaged, so it is left as it is.",
                comment: "A photo's metadata was not saved: its XMP packet does not read."
            )
        case .damagedIPTC:
            String(
                localized: "The picture’s IPTC data is damaged, so it is left as it is.",
                comment: "A photo's metadata was not saved: its IPTC records do not read."
            )
        case .tooLarge:
            String(
                localized: "The picture’s details would no longer fit in the 64 KB a JPEG keeps for them.",
                comment: "A photo's metadata was not saved: an EXIF, XMP or IPTC block would pass 64 KB."
            )
        case .unsupportedLayout:
            String(
                localized: """
                The picture keeps its details in a way Dirnex doesn’t write, such as in a sequence of pictures.
                """,
                comment: "A photo's metadata was not saved: a HEIF with a picture sequence, or metadata stored oddly."
            )
        }
    }
}
