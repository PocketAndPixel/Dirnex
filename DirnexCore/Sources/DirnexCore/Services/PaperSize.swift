import Foundation

/// The papers a PDF's page is named for in Get Info (PLAN.md §M46 ▸ Slice 9): ISO 216's A and B series
/// and the North American sizes, which between them name 93 of the 124 first pages on the development
/// Mac. The rest were slides, booklets and screens, which keep their measurements alone.
public enum PaperSize: String, CaseIterable, Equatable, Sendable {
    case a0, a1, a2, a3, a4, a5, a6
    case b4, b5
    case letter, legal, tabloid, executive, statement

    /// The paper's sides upright, in points (1/72 inch).
    public var size: (width: Double, height: Double) {
        switch self {
        case .a0: Self.millimetres(841, 1189)
        case .a1: Self.millimetres(594, 841)
        case .a2: Self.millimetres(420, 594)
        case .a3: Self.millimetres(297, 420)
        case .a4: Self.millimetres(210, 297)
        case .a5: Self.millimetres(148, 210)
        case .a6: Self.millimetres(105, 148)
        case .b4: Self.millimetres(250, 353)
        case .b5: Self.millimetres(176, 250)
        case .letter: (612, 792)
        case .legal: (612, 1008)
        case .tabloid: (792, 1224)
        case .executive: (522, 756)
        case .statement: (396, 612)
        }
    }

    /// Whether the paper is measured in millimetres where it was made, so its sides are worth saying in
    /// them: an A4 page is 210 × 297 mm, and a Letter page 8.5 × 11 inches, wherever it is read.
    public var isMetric: Bool {
        switch self {
        case .a0, .a1, .a2, .a3, .a4, .a5, .a6, .b4, .b5: true
        case .letter, .legal, .tabloid, .executive, .statement: false
        }
    }

    /// The paper a page of `width` × `height` points is, either way up, within 2 points a side (0.7 mm):
    /// writers round A4's 595.28 × 841.89 to 595 × 842 or 596 × 842, and its nearest neighbour, Letter,
    /// is 17 points narrower.
    public static func matching(width: Double, height: Double) -> PaperSize? {
        let short = min(width, height)
        let long = max(width, height)
        return allCases.first {
            abs($0.size.width - short) <= 2 && abs($0.size.height - long) <= 2
        }
    }

    private static func millimetres(_ width: Double, _ height: Double) -> (Double, Double) {
        (width * 72 / 25.4, height * 72 / 25.4)
    }
}
