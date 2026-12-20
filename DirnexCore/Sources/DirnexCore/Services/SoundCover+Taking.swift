import Foundation

/// A picture offered as a song's cover in Get Info (PLAN.md §M46 ▸ Slice 10): a file dropped, pasted or
/// chosen, or a picture's bytes pasted, taken as a ``SoundCover`` or refused with the reason the tab names.
extension SoundCover {
    /// Why a picture offered is not taken.
    public enum Refusal: Error, Equatable, Sendable {
        /// Larger than ``SoundCover/limit``, told before a file's bytes are read.
        case tooLarge
        /// Not a JPEG or a PNG whose header gives its size.
        case notPicture
        /// The file could not be read, or is not a file.
        case unreadable
    }

    /// The picture in `data`, or why it is refused.
    public static func taking(_ data: Data) -> Result<SoundCover, Refusal> {
        guard data.count <= limit else { return .failure(.tooLarge) }
        return SoundCover(data: data).map { .success($0) } ?? .failure(.notPicture)
    }

    /// The picture in the file at `path`, links followed. Its size is read first, so a file over
    /// ``SoundCover/limit``, a film dropped by mistake among them, is refused without reading it.
    public static func taking(fileAt path: String) -> Result<SoundCover, Refusal> {
        let url = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard let values = try? url.resourceValues(forKeys: [
            .isRegularFileKey,
            .fileSizeKey
        ]), values.isRegularFile == true else { return .failure(.unreadable) }
        if let size = values.fileSize, size > limit { return .failure(.tooLarge) }
        guard let data = FileManager.default.contents(atPath: url.path) else { return .failure(
            .unreadable
        ) }
        return taking(data)
    }
}
