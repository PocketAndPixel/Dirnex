/// What a set of photos holds, for the Image tab of Get Info's multi-selection sheet (PLAN.md §M46 ▸
/// Slice 8): how many there are, how many have no date taken to move, and the first and last dates, which
/// the tab shows before and after the shift.
public struct PhotoBatchSummary: Equatable, Sendable {
    /// The photos read.
    public let count: Int
    /// How many have no date taken. A shift or a zone leaves them as they are.
    public let undated: Int
    /// The earliest date taken, by the moment where the photo names its zone and by the clock otherwise.
    public let earliest: PhotoDate?
    /// The latest, the same way.
    public let latest: PhotoDate?
    /// How many have a place.
    public let placed: Int

    public init(_ photos: [PhotoMetadata]) {
        let dates = photos.compactMap(\.dateTaken)
        count = photos.count
        undated = photos.count - dates.count
        earliest = dates.min { $0.date < $1.date }
        latest = dates.max { $0.date < $1.date }
        placed = photos.count { $0.location != nil }
    }
}

/// What a set of songs holds, for the Audio tab of Get Info's multi-selection sheet (PLAN.md §M46 ▸
/// Slice 8): each field's one value where every song agrees, so the tab can show it, and that they
/// differ where they do not.
public struct SoundBatchSummary: Equatable, Sendable {
    public enum Value: Equatable, Sendable {
        /// Every song has this, or none has the field for `nil`.
        case same(String?)
        /// The songs differ.
        case mixed
    }

    /// The songs read.
    public let count: Int
    private let values: [SoundBatchEdit.Field: Value]

    public init(_ songs: [SoundMetadata]) {
        count = songs.count
        let normalized = songs.map(\.normalized)
        var values: [SoundBatchEdit.Field: Value] = [:]
        for field in SoundBatchEdit.Field.allCases {
            let texts = Set(normalized.map { SoundBatchEdit.text(of: field, in: $0) })
            values[field] = texts.count > 1 ? .mixed : .same(texts.first.flatMap(\.self))
        }
        self.values = values
    }

    /// What the songs hold in `field`.
    public func value(of field: SoundBatchEdit.Field) -> Value {
        values[field] ?? .same(nil)
    }
}
