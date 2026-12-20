import Foundation

/// An M4A's cover written into iTunes' `covr` item (PLAN.md §M46 ▸ Slice 10): a `data` box of type 13 for a
/// JPEG or 14 for a PNG, put first in the item, which is made where the file has none.
///
/// The type is always stated: AVFoundation reads a picture of type 0, but FFmpeg and Dirnex's own reader
/// do not (probed 2026-12-18). An MP4 picture says nothing of what it is of, so the cover is the first one
/// (`MediaTags.coverIndex`). A file with a picture anywhere but `moov/udta/meta/ilst/covr`, a QuickTime
/// keyed artwork, is refused (`unusualTag`), since the reader's order would then not be `covr`'s. The
/// development Mac and its share hold no M4A (probed 2026-12-17), so the shapes are FFmpeg's.
extension MP4Edit {
    /// Writes `change` into the `covr` item, `pictures` being the song's, located in the file, whose
    /// `moov` starts at `moovStart`. Called before anything else changes the box, since the pictures'
    /// places are the file's as read.
    mutating func editCover(
        _ change: SoundPictureChange,
        pictures: [MediaPicture],
        moovStart: UInt64
    ) throws {
        let found = try pictures.map { picture in
            guard let box = coverBox(holding: picture.location.lowerBound, moovStart: moovStart) else {
                throw SoundEditRefusal.unusualTag
            }
            return box
        }
        if let gone = change.removed {
            let (path, data) = found[gone]
            if change.added == nil, children(of: path[path.count - 1]).count == 1 {
                let item = path[path.count - 1]
                try splice(item.start..<item.end, with: [], ancestors: Array(path.dropLast()))
            } else {
                try splice(data.start..<data.end, with: [], ancestors: path)
            }
        }
        guard let cover = change.added else { return }
        let box = Self.data(type: cover.mp4DataType, [UInt8](cover.data))
        if let path = coverItem() {
            let at = path[path.count - 1].bodyStart
            try splice(at..<at, with: box, ancestors: path)
        } else {
            try addItem(Self.box("covr", box).bytes)
        }
    }

    /// The first `covr` item, with the boxes that hold it from `moov` down.
    private func coverItem() -> [Box]? {
        guard let userData = child("udta", of: root), let meta = child("meta", of: userData),
              let list = child("ilst", of: meta), let item = child("covr", of: list)
        else { return nil }
        return [root, userData, meta, list, item]
    }

    /// The `data` box in a `covr` item whose value holds the file offset `start`, with the boxes that hold
    /// it from `moov` down to the item.
    private func coverBox(holding start: UInt64, moovStart: UInt64) -> (path: [Box], data: Box)? {
        guard start >= moovStart, let userData = child("udta", of: root),
              let meta = child("meta", of: userData), let list = child("ilst", of: meta)
        else { return nil }
        let offset = Int(start - moovStart)
        for item in children(of: list) where item.type == "covr" {
            for data in children(of: item) where data.type == "data" && data.bodyStart <= offset
                && offset < data.end {
                return ([root, userData, meta, list, item], data)
            }
        }
        return nil
    }
}
