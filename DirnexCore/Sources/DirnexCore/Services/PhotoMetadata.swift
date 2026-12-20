/// What a person may change of a photo in Get Info (PLAN.md §M46 ▸ Slice 5): when and where it was taken,
/// and what they wrote about it. The camera, the lens and the exposure are what the camera measured, and
/// stay as they are.
///
/// It starts from ImageIO's reading (``init(_:)``), which already reconciles the copies a file holds:
/// EXIF's, XMP's and IPTC's. An edit writes each field into every copy the file has of it, so ImageIO
/// reads the edit back whichever copy it prefers (``PhotoMetadataEdit``).
public struct PhotoMetadata: Equatable, Sendable {
    public var dateTaken: PhotoDate?
    public var location: PhotoLocation?
    public var title: String?
    public var caption: String?
    public var keywords: [String]
    /// 1 to 5 stars, −1 for a photo rejected, `nil` for one not rated.
    public var rating: Int?
    public var creators: [String]
    public var copyright: String?

    public init(
        dateTaken: PhotoDate? = nil,
        location: PhotoLocation? = nil,
        title: String? = nil,
        caption: String? = nil,
        keywords: [String] = [],
        rating: Int? = nil,
        creators: [String] = [],
        copyright: String? = nil
    ) {
        self.dateTaken = dateTaken
        self.location = location
        self.title = title
        self.caption = caption
        self.keywords = keywords
        self.rating = rating
        self.creators = creators
        self.copyright = copyright
    }

    /// What ImageIO read of the photo.
    public init(_ details: PhotoDetails) {
        self.init(
            dateTaken: details.dateTaken,
            location: details.location,
            title: details.title,
            caption: details.caption,
            keywords: details.keywords,
            rating: details.rating,
            creators: details.creators,
            copyright: details.copyright
        )
    }

    /// The same, with an empty text taken as none, empty keywords and creators dropped, and a rating
    /// outside −1 and 1 to 5 taken as none: what the fields mean, so two that mean the same compare
    /// equal.
    public var normalized: PhotoMetadata {
        func text(_ value: String?) -> String? {
            guard let value, !value.isEmpty else { return nil }
            return value
        }
        return PhotoMetadata(
            dateTaken: dateTaken,
            location: location,
            title: text(title),
            caption: text(caption),
            keywords: keywords.filter { !$0.isEmpty },
            rating: rating.flatMap { $0 == -1 || (1...5).contains($0) ? $0 : nil },
            creators: creators.filter { !$0.isEmpty },
            copyright: text(copyright)
        )
    }

    /// Whether `other` reads as the same metadata: the place to ``coordinateTolerance``, and the creators
    /// as one list, since EXIF's `Artist` holds them as one text
    /// ("Ann Smith; Bob Jones") and ImageIO does not split it (probed 2026-12-16).
    public func reads(as other: PhotoMetadata) -> Bool {
        let one = normalized
        let two = other.normalized
        guard Self.sameClock(one.dateTaken, two.dateTaken), one.title == two.title, one.caption == two.caption,
              one.keywords == two.keywords, one.rating == two.rating, one.copyright == two.copyright,
              one.creators.joined(separator: "; ") == two.creators.joined(separator: "; ")
        else { return false }
        switch (one.location, two.location) {
        case (nil, nil): return true
        case let (first?, second?):
            let altitudes: Bool = switch (first.altitude, second.altitude) {
            case (nil, nil): true
            case let (high?, low?): abs(high - low) < 0.01
            default: false
            }
            return abs(first.latitude - second.latitude) < Self.coordinateTolerance
                && abs(first.longitude - second.longitude) < Self.coordinateTolerance && altitudes
        default: return false
        }
    }

    /// How far apart two coordinates may be and still be one place: ImageIO reads EXIF's degrees, minutes
    /// and seconds as minutes to four decimals, so 2° 17′ 40.1316″ comes back as 17.6689′, 6.7 × 10⁻⁷°
    /// off (probed 2026-12-16). 10⁻⁶° is 11 cm.
    static let coordinateTolerance = 1e-6

    /// Whether two dates read the same clock and offset, a missing time of day being midnight, as EXIF,
    /// which always writes one, has it.
    private static func sameClock(_ one: PhotoDate?, _ two: PhotoDate?) -> Bool {
        guard let one, let two else { return one == nil && two == nil }
        return one.year == two.year && one.month == two.month && one.day == two.day
            && (one.hour ?? 0) == (two.hour ?? 0) && (one.minute ?? 0) == (two.minute ?? 0)
            && (one.second ?? 0) == (two.second ?? 0) && one.utcOffset == two.utcOffset
    }

    /// The same, with the fields `changes` names taken from `edited`: what a TIFF's later page should say
    /// once the edit of the first is in it too.
    func taking(_ changes: Changes, from edited: PhotoMetadata) -> PhotoMetadata {
        PhotoMetadata(
            dateTaken: changes.dateTaken ? edited.dateTaken : dateTaken,
            location: changes.location ? edited.location : location,
            title: changes.title ? edited.title : title,
            caption: changes.caption ? edited.caption : caption,
            keywords: changes.keywords ? edited.keywords : keywords,
            rating: changes.rating ? edited.rating : rating,
            creators: changes.creators ? edited.creators : creators,
            copyright: changes.copyright ? edited.copyright : copyright
        )
    }

    /// Whether the edit `changes` and `edited` describe writes over something this page says and `first`,
    /// the page the edit was made on, does not: a field it changes that holds a value here, neither the
    /// first page's nor the new one.
    func isOverwritten(
        by edited: PhotoMetadata,
        changing changes: Changes,
        from first: PhotoMetadata
    ) -> Bool {
        let held = normalized
        // A field with nothing in it here has nothing to lose, and one that says what the first page does
        // loses nothing the person editing did not see.
        let own = Changes(from: first, to: held)
        var lost = changes
        lost.dateTaken = lost.dateTaken && own.dateTaken && held.dateTaken != nil
        lost.location = lost.location && own.location && held.location != nil
        lost.title = lost.title && own.title && held.title != nil
        lost.caption = lost.caption && own.caption && held.caption != nil
        lost.keywords = lost.keywords && own.keywords && !held.keywords.isEmpty
        lost.rating = lost.rating && own.rating && held.rating != nil
        lost.creators = lost.creators && own.creators && !held.creators.isEmpty
        lost.copyright = lost.copyright && own.copyright && held.copyright != nil
        return !held.reads(as: held.taking(lost, from: edited))
    }

    /// The fields an edit changes, from what was read to `edited`.
    struct Changes: Equatable, Sendable {
        var dateTaken = false
        var location = false
        var title = false
        var caption = false
        var keywords = false
        var rating = false
        var creators = false
        var copyright = false

        /// Every field.
        static let all = Changes()

        private init() {
            dateTaken = true
            location = true
            title = true
            caption = true
            keywords = true
            rating = true
            creators = true
            copyright = true
        }

        init(from original: PhotoMetadata, to edited: PhotoMetadata) {
            let original = original.normalized
            let edited = edited.normalized
            dateTaken = original.dateTaken != edited.dateTaken
            location = original.location != edited.location
            title = original.title != edited.title
            caption = original.caption != edited.caption
            keywords = original.keywords != edited.keywords
            rating = original.rating != edited.rating
            creators = original.creators != edited.creators
            copyright = original.copyright != edited.copyright
        }

        var isEmpty: Bool {
            !(dateTaken || location || words)
        }

        /// Whether a field only XMP and IPTC hold changes, or one EXIF holds where the file has it.
        var words: Bool {
            title || caption || keywords || rating || creators || copyright
        }

        /// Whether a changed word has a new value in `edited`, rather than every one being cleared.
        func setsWords(_ edited: PhotoMetadata) -> Bool {
            (title && edited.title != nil) || (caption && edited.caption != nil)
                || (keywords && !edited.keywords.isEmpty) || (rating && edited.rating != nil)
                || (creators && !edited.creators.isEmpty) || (copyright && edited.copyright != nil)
        }
    }
}

extension PhotoDetails {
    /// How many of a TIFF's later pages say something of their own that an edit of the first would write
    /// over, since an edit goes into every page: what to warn of before a save (Oleg, 2026-12-19). A page
    /// that says what the first does is not counted, so a file whose pages agree, as they do once an edit
    /// was saved, does not warn at every later one.
    public func pagesOverwritten(by edited: PhotoMetadata) -> Int {
        let first = PhotoMetadata(self)
        let changes = PhotoMetadata.Changes(from: first, to: edited)
        guard !changes.isEmpty else { return 0 }
        let edited = edited.normalized
        return laterPages.count {
            PhotoMetadata($0).isOverwritten(by: edited, changing: changes, from: first)
        }
    }
}
