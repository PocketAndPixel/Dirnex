import AppKit
import DirnexCore

/// The measures of a tile in the grid (PLAN.md §M47 Slice 4): the square its picture is drawn in, the
/// name under it, and the space around both. The square is `GridTileSize`'s, and everything else is the
/// same at every size.
///
/// So a tile's height says how large its picture is, and a tile is laid out from its own bounds, with
/// nobody to tell it a new size.
enum GridMetrics {
    /// From the tile's edge to its picture and its name, on every side. The cursor's fill reaches the
    /// edge, so this is also how far it goes past the picture.
    static let padding: CGFloat = 8

    /// Between the picture and the name.
    static let nameGap: CGFloat = 4

    /// Two lines of the system font, 16 points each, bold included (`RowDensity` measured one).
    static let nameHeight: CGFloat = 32

    /// The least width a name gets, which is more than the two smallest pictures take. A camera's names
    /// (`DSC_1234.NEF`, `IMG_1234.HEIC`) need 98 points for one line. Of the 4 117 pictures, films and
    /// PDFs on this Mac, half fit on one line at 104 points and a third at 96 (measured 2026-12-23).
    static let leastNameWidth: CGFloat = 104

    /// The least space between two tiles side by side, and the exact space between two lines.
    static let spacing: CGFloat = 8

    /// The corners of the cursor's fill.
    static let cornerRadius: CGFloat = 8

    /// What a tile's height holds beside the picture.
    private static let heightBesidePicture = padding + nameGap + nameHeight + padding

    static func tile(_ size: GridTileSize) -> CGSize {
        CGSize(
            width: max(size.side, leastNameWidth) + 2 * padding,
            height: size.side + heightBesidePicture
        )
    }

    /// The side of the picture's square in a tile this tall.
    static func pictureSide(inTileOfHeight height: CGFloat) -> CGFloat {
        max(height - heightBesidePicture, 0)
    }

    /// From the top edge of a tile this tall to its name.
    static func nameTop(inTileOfHeight height: CGFloat) -> CGFloat {
        height - padding - nameHeight
    }
}
