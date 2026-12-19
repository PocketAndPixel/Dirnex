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
                localized: """
                Only the details of JPEG, HEIC, PNG and TIFF pictures can be changed, and this file doesn’t \
                read as one.
                """,
                comment: "A photo's metadata was not saved: the file is in another format, or damaged."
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
                localized: """
                The picture’s details would no longer fit: a JPEG keeps 64 KB for them, and a TIFF file can’t \
                pass 4 GB.
                """,
                comment: "A photo's metadata was not saved: an EXIF, XMP or IPTC block, or the file, would be too big."
            )
        case .unsupportedLayout:
            String(
                localized: "The picture keeps its details in a way Dirnex can’t change safely.",
                comment: "A photo's metadata was not saved: a HEIF's picture sequence, a PNG with two copies and so on."
            )
        }
    }
}
