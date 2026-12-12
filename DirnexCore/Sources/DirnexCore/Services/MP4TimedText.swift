import Foundation

/// One sample of an MP4's timed text, `tx3g`, or of QuickTime's own, `text` (PLAN.md §M45 ▸ Slice 7).
///
/// A sample is its text's length in two bytes, the text, and boxes after it. The text is UTF-8, or UTF-16
/// behind a byte-order mark. A `styl` box sets runs of it, by character, and only italics, bold and
/// underline are kept, as they are for SubRip; its fonts, sizes and colours are dropped, and so is every
/// other box. A sample with no text is the gap between two lines: half the samples of the four films on
/// Oleg's share are gaps.
enum MP4TimedText {
    /// The sample's lines, or none for a gap.
    static func lines(_ sample: Data) -> [[SubtitleRun]] {
        let length = Int(MP4Bytes.uint16(sample, at: 0))
        let bytes = sample.dropFirst(2).prefix(length)
        guard !bytes.isEmpty else { return [] }
        let text = Array(decoded(Data(bytes)).unicodeScalars)
        return SubtitleText.lines(text, styles: styles(sample, after: 2 + length, count: text.count))
    }

    /// The text of `bytes`. QuickTime's older files hold Mac OS Roman, which is taken for text that is
    /// not UTF-8.
    private static func decoded(_ bytes: Data) -> String {
        let mark = MP4Bytes.uint16(bytes, at: 0)
        if mark == 0xFEFF || mark == 0xFFFE {
            return String(data: bytes, encoding: .utf16) ?? ""
        }
        return String(data: bytes, encoding: .utf8) ?? String(data: bytes, encoding: .macOSRoman) ?? ""
    }

    /// The style of each of `count` characters, from the `styl` box among those at `start`.
    private static func styles(_ sample: Data, after start: Int, count: Int) -> [SubtitleStyle] {
        var styles: [SubtitleStyle] = []
        var offset = start
        while offset + 8 <= sample.count {
            let size = Int(MP4Bytes.uint32(sample, at: offset))
            guard size >= 8, offset + size <= sample.count else { break }
            if MP4Bytes.fourCC(sample, at: offset + 4) == "styl" {
                styles = Array(repeating: [], count: count)
                // Twelve bytes a run: its first character, the one after its last, a font, the face's
                // flags, a size and a colour.
                let stated = Int(MP4Bytes.uint16(sample, at: offset + 8))
                for run in 0..<min(stated, (size - 10) / 12) {
                    let place = offset + 10 + run * 12
                    let first = Int(MP4Bytes.uint16(sample, at: place))
                    let last = min(Int(MP4Bytes.uint16(sample, at: place + 2)), count)
                    let face = MP4Bytes.uint8(sample, at: place + 6)
                    guard first < last else { continue }
                    for index in first..<last {
                        styles[index] = style(face)
                    }
                }
            }
            offset += size
        }
        return styles
    }

    /// `face`'s flags, bold, italic and underline, as a cue keeps them.
    private static func style(_ face: UInt8) -> SubtitleStyle {
        var style: SubtitleStyle = []
        if face & 1 != 0 { style.insert(.bold) }
        if face & 2 != 0 { style.insert(.italic) }
        if face & 4 != 0 { style.insert(.underline) }
        return style
    }
}
