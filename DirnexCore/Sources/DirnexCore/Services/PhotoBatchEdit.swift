/// What Get Info changes across several photos at once (PLAN.md §M46 ▸ Slice 8): the date taken moved by an
/// amount, the zone it is written in, and the place.
///
/// A patch rather than values, as the multi-selection sheet's attributes are: each photo's own date is
/// moved, so photos taken over a week stay a week apart, and a field left alone is not written. A photo
/// with no date taken keeps having none, since there is nothing to move.
public struct PhotoBatchEdit: Equatable, Sendable {
    public enum Zone: Equatable, Sendable {
        /// Each photo keeps the zone it has, or none.
        case leave
        /// Every dated photo takes this offset, seconds east of UTC, or none for `nil`. The clock stays as
        /// written and the moment moves, as a camera set to the wrong zone needs.
        case set(Int?)
    }

    public enum Place: Equatable, Sendable {
        case leave
        /// Every photo takes this place. A new place has no altitude unless it brings one: the camera
        /// measured the old one at the old spot.
        case set(PhotoLocation)
        case remove
    }

    /// Seconds each date taken moves, later where positive.
    public var shift: Int
    public var zone: Zone
    public var place: Place

    public init(shift: Int = 0, zone: Zone = .leave, place: Place = .leave) {
        self.shift = shift
        self.zone = zone
        self.place = place
    }

    /// Whether the edit changes nothing in any photo.
    public var isEmpty: Bool {
        !changesDate && place == .leave
    }

    /// Whether the edit moves a date taken or its zone.
    public var changesDate: Bool {
        shift != 0 || zone != .leave
    }

    /// `metadata` with this edit, or `nil` where the shift takes its date out of the years 1 to 9999.
    public func applied(to metadata: PhotoMetadata) -> PhotoMetadata? {
        var edited = metadata
        if let date = metadata.dateTaken {
            guard var moved = date.shifted(by: shift) else { return nil }
            if case let .set(offset) = zone {
                guard let zoned = moved.withOffset(offset) else { return nil }
                moved = zoned
            }
            edited.dateTaken = moved
        }
        switch place {
        case .leave: break
        case let .set(location): edited.location = location
        case .remove: edited.location = nil
        }
        return edited
    }
}
