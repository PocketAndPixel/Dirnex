import Foundation

/// How a stretch of a subtitle's line is set: the three styles a cue keeps (PLAN.md §M45 ▸ Slice 4).
public struct SubtitleStyle: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let italic = SubtitleStyle(rawValue: 1)
    public static let bold = SubtitleStyle(rawValue: 2)
    public static let underline = SubtitleStyle(rawValue: 4)
}

/// A stretch of a subtitle's line in one style.
public struct SubtitleRun: Hashable, Sendable {
    public var text: String
    public var style: SubtitleStyle

    public init(_ text: String, _ style: SubtitleStyle = []) {
        self.text = text
        self.style = style
    }
}

/// The subtitle formats the core reads (PLAN.md §M45 ▸ Slices 4 and 8): two that are text, and PGS, whose
/// lines are pictures. VobSub, a DVD's pictures, is not read.
public enum SubtitleFormat: Equatable, Sendable {
    /// SubRip, `S_TEXT/UTF8` in Matroska: the cue's text alone, with `<i>`, `<b>` and `<u>`.
    case subRip
    /// ASS, `S_TEXT/ASS`, and SSA, its older form (`S_TEXT/SSA`): an event's fields after its times,
    /// the text last, with override blocks in braces.
    case ass
    /// PGS, `S_HDMV/PGS`: a Blu-ray's display sets (`PGSSubtitles`).
    case pgs

    /// The format of a Matroska subtitle track's codec, or `nil` for one the core does not read.
    public init?(matroskaCodecID: String) {
        switch matroskaCodecID {
        case "S_TEXT/UTF8": self = .subRip
        case "S_TEXT/ASS", "S_TEXT/SSA": self = .ass
        case "S_HDMV/PGS": self = .pgs
        default: return nil
        }
    }
}

/// A cue's text as lines of styled runs (PLAN.md §M45 ▸ Slice 4).
///
/// Italics, bold and underline are kept, from SubRip's tags and from ASS's override tags alike, and
/// everything else is dropped (Oleg, 2026-12-10): colours and fonts, ASS's styles, its positions and
/// moves, and its drawings, whose commands would otherwise read as text. A tag this does not know is
/// left as the text it is, since a subtitle may well say `<3`.
///
/// Every SubRip track on this Mac and its shares (1 931 of them, read 2026-12-11) holds only `<i>`,
/// `<b>`, `<font color>` and `{\an8}`, and line breaks as `\r\n` or `\n`.
public enum SubtitleText {
    /// `text`'s lines, each trimmed of the spaces at its ends; empty lines are left out, so a cue of
    /// nothing but tags has none, and so does PGS, which holds no text.
    public static func lines(_ text: String, format: SubtitleFormat) -> [[SubtitleRun]] {
        var scanner = Scanner(Array(text.unicodeScalars))
        switch format {
        case .subRip: scanner.readSubRip()
        case .ass: scanner.readASS()
        case .pgs: break
        }
        return scanner.builder.finish()
    }

    /// `text`'s lines, each character in the style at its place in `styles`, or plain past its end: an
    /// MP4's text keeps its styles beside it rather than in it (`MP4TimedText`). Nothing in it is read
    /// as a tag.
    static func lines(_ text: [Unicode.Scalar], styles: [SubtitleStyle]) -> [[SubtitleRun]] {
        var scanner = Scanner(text)
        scanner.readPlain(styles: styles)
        return scanner.builder.finish()
    }

    /// The text of a Matroska ASS block: the event's ninth field and what follows it, after
    /// `ReadOrder, Layer, Style, Name, MarginL, MarginR, MarginV, Effect`. A block with fewer fields is
    /// taken whole.
    static func assEventText(_ block: [Unicode.Scalar]) -> ArraySlice<Unicode.Scalar> {
        var commas = 0
        for index in block.indices where block[index] == "," {
            commas += 1
            if commas == 8 { return block[(index + 1)...] }
        }
        return block[...]
    }
}

// MARK: - Reading

extension SubtitleText {
    /// Reads one cue's text a scalar at a time into `builder`.
    private struct Scanner {
        let scalars: [Unicode.Scalar]
        var index: Int
        var builder = Builder()
        /// Inside an ASS drawing (`\p1` to `\p0`), whose text is a path's commands.
        var isDrawing = false
        /// The letters after a backslash that ASS reads as an escape: `\N`, `\n` and `\h`.
        static let escapes = Set("Nnh".unicodeScalars)

        init(_ scalars: [Unicode.Scalar]) {
            self.scalars = scalars
            index = 0
        }

        mutating func readSubRip() {
            while index < scalars.count {
                let scalar = scalars[index]
                if readLineBreak() { continue }
                if scalar == "<", readTag() { continue }
                if scalar == "{", scalars.at(index + 1) == "\\", readOverrides() { continue }
                append(scalar)
                index += 1
            }
        }

        mutating func readASS() {
            index = SubtitleText.assEventText(scalars).startIndex
            while index < scalars.count {
                let scalar = scalars[index]
                if readLineBreak() { continue }
                if scalar == "{", readOverrides() { continue }
                if scalar == "\\", let next = scalars.at(index + 1), Self.escapes.contains(next) {
                    // `\N` breaks the line; `\n` does only under a wrap style the event does not
                    // carry here, and is a space otherwise; `\h` is a space that does not break.
                    switch next {
                    case "N": builder.breakLine()
                    case "n": append(" ")
                    default: append("\u{A0}")
                    }
                    index += 2
                    continue
                }
                append(scalar)
                index += 1
            }
        }

        mutating func readPlain(styles: [SubtitleStyle]) {
            while index < scalars.count {
                builder.set([.italic, .bold, .underline], false)
                if let style = styles.at(index) { builder.set(style, true) }
                if readLineBreak() { continue }
                append(scalars[index])
                index += 1
            }
        }

        /// The text of the cue, unless it is a drawing's commands.
        private mutating func append(_ scalar: Unicode.Scalar) {
            if !isDrawing { builder.append(scalar) }
        }

        /// A line break as `\r\n`, `\n` or `\r`, read and kept.
        private mutating func readLineBreak() -> Bool {
            switch scalars[index] {
            case "\r":
                index += scalars.at(index + 1) == "\n" ? 2 : 1
            case "\n":
                index += 1
            default:
                return false
            }
            builder.breakLine()
            return true
        }

        /// A SubRip tag at `index`, `<i>` or `</font>`, read and applied; `false`, reading nothing, for
        /// a `<` that starts no tag this knows.
        private mutating func readTag() -> Bool {
            var cursor = index + 1
            let closes = scalars.at(cursor) == "/"
            if closes { cursor += 1 }
            let nameStart = cursor
            while let scalar = scalars.at(cursor), scalar.properties.isAlphabetic {
                cursor += 1
            }
            let name = String(String.UnicodeScalarView(scalars[nameStart..<cursor])).lowercased()
            guard ["i", "b", "u", "s", "font"].contains(name) else { return false }
            // Attributes follow a space: `<font color="#ffff00">`.
            if scalars.at(cursor) != ">" {
                guard let scalar = scalars.at(cursor), scalar.properties.isWhitespace else { return false }
                while let scalar = scalars.at(cursor), scalar != ">", scalar != "<", scalar != "\n" {
                    cursor += 1
                }
                guard scalars.at(cursor) == ">" else { return false }
            }
            index = cursor + 1
            let style: SubtitleStyle? = switch name {
            case "i": .italic
            case "b": .bold
            case "u": .underline
            default: nil
            }
            if let style { builder.set(style, !closes) }
            return true
        }

        /// An override block at `index`, `{\i1\an8}`, read and its italics, bold, underline, resets and
        /// drawings applied; `false`, reading nothing, for a `{` never closed. Text inside a block
        /// that is not a tag is a comment.
        private mutating func readOverrides() -> Bool {
            guard let close = scalars[index...].firstIndex(of: "}") else { return false }
            var cursor = index + 1
            while cursor < close {
                guard scalars[cursor] == "\\" else {
                    cursor += 1
                    continue
                }
                cursor += 1
                let nameStart = cursor
                // `\1c` and `\3a` start with their digit.
                if let scalar = scalars.at(cursor), scalar.properties.numericType != nil, cursor < close {
                    cursor += 1
                }
                while cursor < close, scalars[cursor].properties.isAlphabetic {
                    cursor += 1
                }
                let name = String(String.UnicodeScalarView(scalars[nameStart..<cursor]))
                let argumentStart = cursor
                while cursor < close, scalars[cursor] != "\\", scalars[cursor] != "(" {
                    cursor += 1
                }
                let argument = String(String.UnicodeScalarView(scalars[argumentStart..<cursor]))
                if cursor < close, scalars[cursor] == "(" {
                    cursor = closingParenthesis(from: cursor, before: close)
                }
                apply(name, argument.trimmingCharacters(in: .whitespaces))
            }
            index = close + 1
            return true
        }

        /// Past the `)` matching the `(` at `open`, or `limit` when it is not closed before it. Nested,
        /// since `\t(…)` holds tags of its own.
        private func closingParenthesis(from open: Int, before limit: Int) -> Int {
            var depth = 0
            for cursor in open..<limit {
                switch scalars[cursor] {
                case "(": depth += 1
                case ")":
                    depth -= 1
                    if depth == 0 { return cursor + 1 }
                default: break
                }
            }
            return limit
        }

        /// One override tag. `\i`, `\b` and `\u` with no value go back to the event's style, which is
        /// dropped, so they turn their style off; `\b` takes a weight as well as 0 and 1.
        private mutating func apply(_ name: String, _ argument: String) {
            let value = Int(argument)
            switch name {
            case "i": builder.set(.italic, (value ?? 0) != 0)
            case "u": builder.set(.underline, (value ?? 0) != 0)
            case "b": builder.set(.bold, value == 1 || (value ?? 0) > 400)
            case "p": isDrawing = (value ?? 0) > 0
            default:
                // `\r` and `\rStyle` reset to a style, which is dropped.
                if name.hasPrefix("r") { builder.set([.italic, .bold, .underline], false) }
            }
        }
    }

    /// Lines of runs, gathered as the scanner reads.
    private struct Builder {
        var lines: [[SubtitleRun]] = [[]]
        var style: SubtitleStyle = []
        var pending = String.UnicodeScalarView()

        mutating func append(_ scalar: Unicode.Scalar) {
            // A NUL ends some muxers' blocks.
            if scalar != "\0" { pending.append(scalar) }
        }

        mutating func set(_ change: SubtitleStyle, _ isOn: Bool) {
            let next = isOn ? style.union(change) : style.subtracting(change)
            guard next != style else { return }
            flush()
            style = next
        }

        mutating func breakLine() {
            flush()
            lines.append([])
        }

        private mutating func flush() {
            guard !pending.isEmpty else { return }
            let text = String(pending)
            pending = String.UnicodeScalarView()
            if let last = lines[lines.count - 1].last, last.style == style {
                lines[lines.count - 1][lines[lines.count - 1].count - 1].text += text
            } else {
                lines[lines.count - 1].append(SubtitleRun(text, style))
            }
        }

        mutating func finish() -> [[SubtitleRun]] {
            flush()
            return lines.compactMap(Self.trimmed)
        }

        /// `line` without the spaces at its two ends, or `nil` when nothing else is left.
        private static func trimmed(_ line: [SubtitleRun]) -> [SubtitleRun]? {
            var runs = line
            while let first = runs.first {
                let text = String(first.text.drop { $0.isWhitespace && $0 != "\u{A0}" })
                if text.isEmpty { runs.removeFirst() } else {
                    runs[0].text = text
                    break
                }
            }
            while let last = runs.last {
                var text = last.text
                while let end = text.last, end.isWhitespace, end != "\u{A0}" {
                    text.removeLast()
                }
                if text.isEmpty { runs.removeLast() } else {
                    runs[runs.count - 1].text = text
                    break
                }
            }
            return runs.isEmpty ? nil : runs
        }
    }
}

extension Array {
    /// The element at `index`, or `nil` past either end.
    fileprivate func at(_ index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
