import AppKit

/// How wide file names are drawn, for a whole folder at once (PLAN.md §M47 Slice 8).
///
/// **A sum of the glyphs' own widths and not a layout.** Laying out 100 000 names takes 1.1 s, and adding up
/// widths kept in a table 7 ms (measured 2026-12-23), which is what lets Brief view fit its columns to the
/// longest name at every reload. The sum leaves out kerning, so it is up to a few points too wide and never
/// more than one too narrow, which ``longest(in:)`` makes up for. Arabic, Hindi and joined emoji come out
/// wider than they are drawn, by as much as two thirds, and a column of them has room to spare.
@MainActor
final class FileNameRuler {
    /// For a marked name, which is drawn bold and so is the widest a name gets.
    static let marked = FileNameRuler(font: .boldSystemFont(ofSize: NSFont.systemFontSize))

    private let font: NSFont
    /// The width of each UTF-16 unit met so far, and `-1` for the others.
    private var widths = [CGFloat](repeating: -1, count: Int(UInt16.max) + 1)

    init(font: NSFont) {
        self.font = font
    }

    /// The room the longest of `names` takes, in whole points, and 0 for none.
    func longest(in names: some Sequence<String>) -> CGFloat {
        let longest = names.reduce(0) { max($0, width(of: $1)) }
        return longest > 0 ? longest.rounded(.up) + 1 : 0
    }

    func width(of name: String) -> CGFloat {
        var width: CGFloat = 0
        for unit in name.utf16 {
            // A Korean name can be stored as its letters, three to a syllable drawn as one.
            if Self.hangulLetters.contains(unit) {
                let composed = name.precomposedStringWithCanonicalMapping
                return composed.utf16.reduce(0) { $0 + self.width(of: $1) }
            }
            width += self.width(of: unit)
        }
        return width
    }

    private static let hangulLetters: ClosedRange<UInt16> = 0x1100...0x11FF

    private func width(of unit: UInt16) -> CGFloat {
        let known = widths[Int(unit)]
        if known >= 0 { return known }
        let width = measure(unit)
        widths[Int(unit)] = width
        return width
    }

    private func measure(_ unit: UInt16) -> CGFloat {
        // Half of a character outside the first 65 536, an emoji for nearly every file: 19 points at size 13.
        if UTF16.isSurrogate(unit) { return font.pointSize * 0.75 }
        // A control character is drawn as the picture of itself (`FileNameDisplay`).
        var drawn = unit < 0x20 ? unit + 0x2400 : unit
        var glyph: CGGlyph = 0
        if CTFontGetGlyphsForCharacters(font, &drawn, &glyph, 1) {
            return CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1)
        }
        // In another font, which the text system picks.
        let character = String(utf16CodeUnits: [drawn], count: 1)
        return character.size(withAttributes: [.font: font]).width
    }
}
