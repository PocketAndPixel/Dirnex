// Written from docs/MPEG4-VIDEO.md ▸ B-pictures ▸ Time and ▸ Interlacing ▸ Field direct mode, which
// describe FFmpeg's decoder in our own words. Nothing here is translated from FFmpeg's code.

/// How far a B-picture lies from its two references, in ticks of the layer's time resolution: what
/// direct mode scales the future reference's vectors by. Field direct mode scales by the same
/// distances counted in fields.
struct DirectTiming: Equatable {
    /// TRB: from the past reference to the B-picture.
    let fromPast: Int
    /// TRD: from the past reference to the future one.
    let between: Int
    /// The same two in fields (PBf and PPf).
    var fieldFromPast = 2
    var fieldBetween = 4

    /// What a plane that is not a B-plane is given, which nothing reads.
    static let none = DirectTiming(fromPast: 0, between: 1)
}

/// The time each plane header states, kept the way FFmpeg keeps it, so that a B-plane's distances
/// come out as FFmpeg's do.
struct PlaneClock {
    /// The time base in whole seconds, and the one in force before the latest I- or P-plane, which a
    /// B-plane's seconds count from.
    private var base = 0
    private var previousBase = 0
    /// The latest I- or P-plane's time, and its distance from the one before (TRD).
    private var anchorTime = 0
    private var anchorDistance = 0
    /// The unit field distances count in: the first TRB since the last layer header, or 0 before one.
    private var fieldUnit = 0

    /// A group-of-planes header's time code sets the base.
    mutating func startGroup(hours: Int, minutes: Int, seconds: Int) {
        base = hours * 3600 + minutes * 60 + seconds
    }

    /// A layer header forgets the field distances' unit.
    mutating func readLayer() {
        fieldUnit = 0
    }

    /// Moves the clock to `header`'s plane, coded or not. For a B-plane, gives its distances, or nil
    /// when it does not lie strictly between its references, which FFmpeg takes for pictures out of
    /// order and drops. In an interlaced layer FFmpeg also drops one whose field distances are out of
    /// order.
    mutating func advance(to header: PlaneHeader, resolution: Int, interlaced: Bool) -> DirectTiming? {
        if header.kind == .bidirectional {
            let time = (previousBase &+ header.seconds) &* resolution &+ header.increment
            let fromPast = anchorDistance &- (anchorTime &- time)
            guard anchorDistance > 0, fromPast > 0, fromPast < anchorDistance else { return nil }
            var timing = DirectTiming(fromPast: fromPast, between: anchorDistance)
            if fieldUnit == 0 { fieldUnit = fromPast }
            let past = Self.fields(anchorTime &- anchorDistance, unit: fieldUnit)
            let fieldBetween = 2 &* (Self.fields(anchorTime, unit: fieldUnit) &- past)
            let fieldFromPast = 2 &* (Self.fields(time, unit: fieldUnit) &- past)
            if fieldBetween > fieldFromPast, fieldFromPast > 1 {
                timing.fieldFromPast = fieldFromPast
                timing.fieldBetween = fieldBetween
            } else if interlaced {
                return nil
            }
            return timing
        }
        previousBase = base
        base &+= header.seconds
        let time = base &* resolution &+ header.increment
        anchorDistance = time &- anchorTime
        anchorTime = time
        return nil
    }

    /// `time` over `unit`, rounded to the nearest whole number, a half rounding away from zero.
    static func fields(_ time: Int, unit: Int) -> Int {
        let half = unit >> 1
        return (time >= 0 ? time &+ half : time &- half) / unit
    }
}
