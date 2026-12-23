import AppKit

/// The measures of a tile in the grid (PLAN.md §M47 Slice 4): the square its picture is drawn in, the
/// name under it, and the space around both.
enum GridMetrics {
    /// The side of the picture's square, in points. Quick Look's pictures were measured at this size
    /// (PLAN.md §M47 ▸ P0), and here the first lines of a text file can be read.
    static let pictureSide: CGFloat = 128

    /// From the tile's edge to its picture and its name, on every side. The cursor's fill reaches the
    /// edge, so this is also how far it goes past the picture.
    static let padding: CGFloat = 8

    /// Between the picture and the name.
    static let nameGap: CGFloat = 4

    /// Two lines of the system font, 16 points each, bold included (`RowDensity` measured one).
    static let nameHeight: CGFloat = 32

    /// The least space between two tiles side by side, and the exact space between two lines.
    static let spacing: CGFloat = 8

    /// From the tile's top edge to its name.
    static let nameTop = padding + pictureSide + nameGap

    static let tile = CGSize(
        width: pictureSide + 2 * padding,
        height: nameTop + nameHeight + padding
    )

    /// The corners of the cursor's fill.
    static let cornerRadius: CGFloat = 8
}
