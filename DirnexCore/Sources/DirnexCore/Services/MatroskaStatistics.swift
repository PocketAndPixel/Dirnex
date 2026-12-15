import Foundation

/// What mkvmerge counted of a track as it wrote it, kept in the file's `Tags` (PLAN.md §M46 ▸ Slice 1).
///
/// mkvmerge writes these "statistics tags" for every track: `BPS`, `DURATION`, `NUMBER_OF_FRAMES` and
/// `NUMBER_OF_BYTES`, one `Tag` a track, aimed at it by its UID. They are the one place a Matroska file
/// says how many bits a second each track takes, which nothing in its head does. FFmpeg copies them when
/// it remuxes such a file, with the language added to the name (`BPS-eng`).
public struct MatroskaTrackStatistics: Equatable, Sendable {
    public var bitRate: Int?
    public var frameCount: Int?
    public var byteCount: Int?

    public init(bitRate: Int? = nil, frameCount: Int? = nil, byteCount: Int? = nil) {
        self.bitRate = bitRate
        self.frameCount = frameCount
        self.byteCount = byteCount
    }
}

extension MatroskaFile {
    static let tagID: UInt32 = 0x7373
    static let targetsID: UInt32 = 0x63C0
    static let tagTrackUIDID: UInt32 = 0x63C5
    static let simpleTagID: UInt32 = 0x67C8
    static let tagNameID: UInt32 = 0x45A3
    static let tagStringID: UInt32 = 0x4487

    /// The statistics the file's `Tags` hold, by track UID: empty for a file with no tags or none of
    /// these, which is any file mkvmerge did not write.
    ///
    /// One read: mkvmerge puts the `Tags` after the clusters and names them in the `SeekHead`, about
    /// 4 KiB at the end of a film. A `Tags` element that is not where the file says, or larger than the
    /// head's limit, reads as none rather than failing the film.
    public func trackStatistics() throws -> [UInt64: MatroskaTrackStatistics] {
        guard let tagsOffset, tagsOffset < segmentEnd else { return [:] }
        var reader = EBMLReader(source: source)
        guard let tags = try reader.element(at: tagsOffset), tags.id == MatroskaHead.tags,
              let size = tags.size, size <= UInt64(Self.headElementLimit),
              let end = tags.end, end <= source.length
        else { return [:] }
        var statistics: [UInt64: MatroskaTrackStatistics] = [:]
        for tag in try reader.children(of: tags) where tag.id == Self.tagID {
            var tracks: [UInt64] = []
            var values: [String: String] = [:]
            for child in try reader.children(of: tag) {
                if child.id == Self.targetsID {
                    for target in try reader.children(of: child) where target.id == Self.tagTrackUIDID {
                        if let uid = try reader.unsigned(target), uid != 0 { tracks.append(uid) }
                    }
                } else if child.id == Self.simpleTagID, let (name, value) = try Self.simpleTag(
                    child,
                    with: &reader
                ) {
                    values[name] = value
                }
            }
            // A tag aimed at several tracks, or at none, says nothing about any one of them.
            guard tracks.count == 1, let track = tracks.first else { continue }
            let read = MatroskaTrackStatistics(
                bitRate: values["BPS"].flatMap { Int($0) },
                frameCount: values["NUMBER_OF_FRAMES"].flatMap { Int($0) },
                byteCount: values["NUMBER_OF_BYTES"].flatMap { Int($0) }
            )
            if read != MatroskaTrackStatistics() { statistics[track] = read }
        }
        return statistics
    }

    /// A `SimpleTag`'s name, upper-cased with any language FFmpeg added cut off, and its text.
    private static func simpleTag(
        _ element: EBMLElement,
        with reader: inout EBMLReader
    ) throws -> (String, String)? {
        var name: String?
        var value: String?
        for child in try reader.children(of: element) {
            if child.id == tagNameID { name = try reader.string(child) }
            if child.id == tagStringID { value = try reader.string(child) }
        }
        guard let name, let value else { return nil }
        let base = name.split(separator: "-", maxSplits: 1).first.map(String.init) ?? name
        return (base.uppercased(), value.trimmingCharacters(in: .whitespaces))
    }
}
