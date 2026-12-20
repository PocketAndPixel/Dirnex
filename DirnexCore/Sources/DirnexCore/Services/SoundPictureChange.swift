import Foundation

/// A picture as a song holds it once an edit is written (PLAN.md §M46 ▸ Slice 10): one it had, by its index
/// among the pictures read before, or the new cover.
enum SoundPictureSlot: Equatable, Sendable {
    case kept(Int)
    case cover(SoundCover)

    /// The pictures of a song whose edit leaves them alone: each of the `count` it had, in its place.
    static func unchanged(_ count: Int) -> [SoundPictureSlot] {
        (0..<count).map(SoundPictureSlot.kept)
    }

    /// The bytes `slots` should read as, `old` being the pictures' bytes before the write, or `nil` where
    /// a slot names a picture `old` does not have.
    static func bytes(_ slots: [SoundPictureSlot], old: [Data]) -> [Data]? {
        var bytes: [Data] = []
        for slot in slots {
            switch slot {
            case let .kept(index):
                guard old.indices.contains(index) else { return nil }
                bytes.append(old[index])
            case let .cover(cover):
                bytes.append(cover.data)
            }
        }
        return bytes
    }
}

/// What an edit of a song's cover changes among its pictures (PLAN.md §M46 ▸ Slice 10).
///
/// **The cover is the picture Get Info shows** (`MediaTags.coverIndex`): the first front cover, else the
/// first picture. Taking it away takes that one. Setting it replaces that one with the new picture, written
/// as a front cover **before every other picture**, since macOS shows an MP3's or an M4A's first picture
/// whatever its type (probed 2026-12-18). Every other picture stays, in its order, byte for byte.
struct SoundPictureChange: Equatable, Sendable {
    /// The index, among the song's pictures, of the one the edit takes away.
    let removed: Int?
    /// The picture the edit writes first.
    let added: SoundCover?

    /// The change `edit` makes to `pictures`, read from `source`, or `nil` where it changes nothing: no
    /// edit, the cover taken from a song with none, or a cover set that the song already has first, as a
    /// front cover of these bytes, which a batch meets on every song it gave that cover before. A FLAC
    /// cover stated as 0×0, as FFmpeg and libFLAC 1.2.1 and 1.3.3 write 80 of the share's (probed
    /// 2026-12-18), counts as the same.
    init?(_ edit: SoundCoverEdit?, pictures: [MediaPicture], source: any RandomAccessByteSource) throws {
        var tags = MediaTags()
        tags.pictures = pictures
        let cover = tags.coverIndex
        switch edit {
        case nil:
            return nil
        case .remove:
            guard let cover else { return nil }
            removed = cover
            added = nil
        case let .set(new):
            if cover == 0, new.isWritten(as: pictures[0]), try pictures[0].data(from: source) == new.data {
                return nil
            }
            removed = cover
            added = new
        }
    }

    /// The pictures once written, among the `count` the song has.
    func slots(count: Int) -> [SoundPictureSlot] {
        let kept = (0..<count).filter { $0 != removed }.map(SoundPictureSlot.kept)
        return (added.map { [.cover($0)] } ?? []) + kept
    }
}
