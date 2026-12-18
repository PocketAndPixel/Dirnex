import Foundation

/// An MP3's cover written into its ID3v2 tag (PLAN.md §M46 ▸ Slice 10): an `APIC` frame in the tag's own
/// version, a front cover named by its MIME type with no description, put before every other picture.
///
/// Every reader tried takes 2.3 and 2.4 alike, and macOS shows the first picture whatever its type, while
/// FFmpeg skips one with no MIME type (probed 2026-12-18), so the frame always names one. No MP3 on the
/// development Mac or its share has a cover, and their padding is 1.5 KB at the median, so a cover there is
/// written with the whole file.
extension ID3v2TagEdit {
    /// Where a change of the cover acts in the tag.
    struct CoverPlace {
        /// The frame the change takes out, by its index in `frames`.
        let removed: Int?
        /// The first `APIC` frame, which the new one goes before. Every one counts, one the reader could
        /// not make sense of included.
        let first: Int?
        /// The new cover's frame.
        let frame: Data?
    }

    /// Where `change` acts among the frames, `pictures` being what the reader found in them.
    func coverPlace(_ change: SoundPictureChange, pictures: [MediaPicture]) throws -> CoverPlace {
        let removed = change.removed.flatMap { gone in
            let start = pictures[gone].location.lowerBound
            return frames.firstIndex { frame in
                frame.id == "APIC" && UInt64(10 + frame.range.lowerBound) <= start
                    && start < UInt64(10 + frame.range.upperBound)
            }
        }
        guard change.removed == nil || removed != nil else { throw SoundEditRefusal.unusualTag }
        return CoverPlace(
            removed: removed,
            first: frames.firstIndex { $0.id == "APIC" },
            frame: change.added.map { Self.pictureFrame($0, version: version) }
        )
    }

    /// An `APIC` frame holding `cover`: Latin-1, its MIME type, the front cover's number, an empty
    /// description, then the bytes.
    static func pictureFrame(_ cover: SoundCover, version: Int) -> Data {
        let mime = Data(cover.mimeType.utf8)
        let head = Data([0]) + mime + Data([0, UInt8(MediaPicture.frontCover), 0])
        return frame("APIC", body: head + cover.data, version: version)
    }
}
