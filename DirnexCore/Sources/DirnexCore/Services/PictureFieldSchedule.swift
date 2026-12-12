import Foundation

/// The pictures to show once each interlaced one is shown as its two fields (PLAN.md §M42 ▸
/// Deinterlacing): each field for half its picture's time, with the pictures either side of it, from
/// which the deinterlacer makes up the lines the field leaves out.
///
/// Each field was filmed at its own moment, so a PAL picture's two fields shown 20 ms apart move as the
/// broadcast did; shown together they comb, and one of them alone halves the motion. A picture is
/// handed on once the next in showing order has come, since its second field is made with the next
/// picture, or once the track has ended. The first picture after a start or a seek, and the last, stand
/// in for the neighbour they lack.
public struct PictureFieldSchedule<Picture> {
    /// A picture to show, whole or as one of its fields.
    public struct Shown {
        public let time: Int64
        public let duration: Int64?
        public let picture: Picture
        /// For one field of an interlaced picture, which field and the pictures either side; `nil` for
        /// a picture shown whole.
        public let field: Field?
    }

    /// One field of an interlaced picture, and the pictures shown before and after it.
    public struct Field {
        public let previous: Picture
        public let next: Picture
        /// Whether this is the later of the picture's two fields.
        public let isSecond: Bool
        /// Whether the field shown is the top one: the first field of a picture shown top field first,
        /// or the second of one shown bottom field first.
        public let isTop: Bool
    }

    fileprivate struct Waiting {
        let picture: Picture
        let scan: PictureScan
        let time: Int64
        let duration: Int64?
    }

    private var previous: Picture?
    private var waiting: Waiting?
    private var ready: [Shown] = []
    /// How long the last picture split was shown, for the track's last picture, which has no next.
    private var lastLength: Int64?
    private var ended = false

    public init() {}

    /// The next picture in showing order, how its fields are shown, and when and for how long it is
    /// shown.
    public mutating func add(_ picture: Picture, scan: PictureScan, time: Int64, duration: Int64?) {
        let next = Waiting(picture: picture, scan: scan, time: time, duration: duration)
        if let waiting { hand(waiting, before: next) }
        waiting = next
    }

    /// The track has no more pictures: the last one is handed on.
    public mutating func endOfTrack() {
        if let waiting { hand(waiting, before: nil) }
        waiting = nil
        ended = true
    }

    /// The next picture or field to show, if one is ready.
    public mutating func next() -> Shown? {
        ready.isEmpty ? nil : ready.removeFirst()
    }

    /// Whether the track has ended and everything in it has been handed out.
    public var isFinished: Bool {
        ended && waiting == nil && ready.isEmpty
    }

    /// Drop everything, as for a seek.
    public mutating func reset() {
        previous = nil
        waiting = nil
        ready = []
        lastLength = nil
        ended = false
    }

    private mutating func hand(_ current: Waiting, before next: Waiting?) {
        defer { previous = current.picture }
        guard case let .interlaced(topFieldFirst) = current.scan else {
            ready.append(
                Shown(
                    time: current.time,
                    duration: current.duration,
                    picture: current.picture,
                    field: nil
                )
            )
            return
        }
        // A picture lasts until the next one, whatever length it states. mkvmerge states a field's
        // length for interlaced MPEG-2: 20 ms in a PAL file whose pictures are 40 ms apart, measured
        // 2026-12-08, which halved would show both fields within the first half of the picture.
        let gap = next.map { $0.time - current.time }.flatMap { $0 > 0 ? $0 : nil }
        let length = gap ?? lastLength ?? current.duration
        let neighbours = (previous ?? current.picture, next?.picture ?? current.picture)
        func field(second: Bool) -> Field {
            Field(
                previous: neighbours.0,
                next: neighbours.1,
                isSecond: second,
                isTop: topFieldFirst != second
            )
        }
        guard let length, length > 1 else {
            // With no length to halve, the first field alone, for as long as the picture would be.
            ready.append(
                Shown(
                    time: current.time,
                    duration: current.duration,
                    picture: current.picture,
                    field: field(second: false)
                )
            )
            return
        }
        lastLength = length
        let half = length / 2
        ready.append(
            Shown(
                time: current.time,
                duration: half,
                picture: current.picture,
                field: field(second: false)
            )
        )
        ready.append(Shown(
            time: current.time + half,
            duration: length - half,
            picture: current.picture,
            field: field(second: true)
        ))
    }
}

extension PictureFieldSchedule.Shown: Sendable where Picture: Sendable {}
extension PictureFieldSchedule.Field: Sendable where Picture: Sendable {}
extension PictureFieldSchedule.Waiting: Sendable where Picture: Sendable {}
extension PictureFieldSchedule: Sendable where Picture: Sendable {}
