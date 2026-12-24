import AppKit
import DirnexCore

/// The measures of a row in Brief view (PLAN.md §M47 Slice 8): an icon and a name beside it, as tall as a
/// row of the list is.
///
/// **One width for every column, which is the longest name's, up to half the pane.** So two columns are
/// always on screen whole: of the 48 folders of the home folder measured on 2026-12-23, a quarter hold a name
/// that would have taken a pane of 600 points to itself. A name longer than that is cut off at its end, and
/// read whole under the pointer or on a held ⌘, as in the list, whose Name column is about as wide.
struct BriefMetrics: Equatable {
    /// How tall a row is and how large its icon, by the same setting as the list's.
    var density: RowDensity

    /// The room the longest name in the folder takes (`FileNameRuler`).
    var longestName: CGFloat

    /// From the row's edges to its icon and to the end of its name.
    static let padding: CGFloat = 5

    /// Between the icon and the name, as in the list.
    static let iconGap: CGFloat = 5

    /// One line of the system font, bold included (`RowDensity` measured it).
    static let nameHeight: CGFloat = 16

    /// What a label keeps free beside its text, both sides together.
    static let labelInset: CGFloat = 4

    /// One badge of any kind and the space before it, the widest being the cloud's at 22 points. Kept in every
    /// folder, or the columns would move when the badges come in, after the names. Without it a changed file
    /// in a Git folder lost the end of its name beside its letter, with half the pane empty.
    static let badgeRoom: CGFloat = 26

    /// Between two columns. A rectangle can be begun there.
    static let gap: CGFloat = 8

    /// The least a row is wide, for a folder of very short names, and the least it gives up to a second
    /// column in a narrow pane.
    static let leastWidth: CGFloat = 96
    static let leastCutWidth: CGFloat = 160

    /// The corners of the cursor's fill.
    static let cornerRadius: CGFloat = 4

    /// Where the name begins.
    static func nameLeading(_ density: RowDensity) -> CGFloat {
        padding + density.iconSize + iconGap
    }

    /// The size of a row in a pane `width` wide, in whole points.
    func row(inPaneOf width: CGFloat) -> CGSize {
        let whole = Self.nameLeading(density) + longestName + Self.labelInset + Self.badgeRoom
            + Self.padding
        let half = (width / 2).rounded(.down) - Self.gap
        let most = max(min(max(half, Self.leastCutWidth), width.rounded(.down) - Self.gap), 1)
        return CGSize(
            width: min(max(whole.rounded(.up), Self.leastWidth), most),
            height: density.rowHeight
        )
    }
}
