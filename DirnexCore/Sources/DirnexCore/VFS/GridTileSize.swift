import Foundation

/// How big the tiles of a grid are, as the side of the square a picture is drawn in (PLAN.md §M47
/// Slice 6).
///
/// A few named sizes and not a free number. Quick Look remembers a picture for the size it was asked at
/// and makes every other size from the file again, so a slider would load the folder afresh at every
/// point it passed (PLAN.md §M47 ▸ P0). Each step is a third to a half larger than the one before.
///
/// The raw value is what is saved, so a case may not be renamed.
public enum GridTileSize: String, CaseIterable, Sendable, Identifiable {
    case extraSmall
    case small
    case medium
    case large
    case extraLarge

    /// What a grid opens with until somebody chooses, and what ⌘0 goes back to.
    public static let standard = GridTileSize.medium

    /// The size saved as `rawValue`, or ``standard`` for none and for one this build does not know.
    public init(saved rawValue: String?) {
        self = rawValue.flatMap(GridTileSize.init(rawValue:)) ?? .standard
    }

    public var id: String { rawValue }

    /// The side of the picture's square, in points.
    ///
    /// None is under ``RowIcon/pageSide``: from there a page of text can be told from another, and
    /// every file is asked for a picture. The largest is what `RowIconCache`'s budget was measured at.
    public var side: CGFloat {
        switch self {
        case .extraSmall: 64
        case .small: 96
        case .medium: 128
        case .large: 192
        case .extraLarge: 256
        }
    }

    /// The next size in `direction`, or `nil` at the end of the steps.
    public func next(_ direction: QuickViewZoom.Direction) -> GridTileSize? {
        let sizes = Self.allCases
        guard let index = sizes.firstIndex(of: self) else { return nil }
        let next = direction == .larger ? index + 1 : index - 1
        return sizes.indices.contains(next) ? sizes[next] : nil
    }
}
