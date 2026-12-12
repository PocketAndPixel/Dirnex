import Foundation
import Testing

@testable import DirnexCore

/// SubRip's and ASS's text as lines of styled runs (PLAN.md §M45 ▸ Slice 4): italics, bold and
/// underline kept, everything else dropped, and a tag nobody knows left as the text it is.
@Suite("Subtitle text")
struct SubtitleTextTests {
    private typealias Run = SubtitleRun

    private func subRip(_ text: String) -> [[Run]] {
        SubtitleText.lines(text, format: .subRip)
    }

    /// An ASS block's text, after the eight fields Matroska keeps before it.
    private func ass(_ text: String) -> [[Run]] {
        SubtitleText.lines("0,0,Default,,0,0,0,," + text, format: .ass)
    }

    @Test("SubRip's lines, broken by \\r\\n, \\n or \\r, each trimmed, empty ones left out")
    func subRipLines() {
        #expect(
            subRip("One\r\nTwo\nThree\rFour") == [
                [Run("One")],
                [Run("Two")],
                [Run("Three")],
                [Run("Four")]
            ]
        )
        #expect(subRip(" \r\n  padded  \r\n\r\n") == [[Run("padded")]])
        #expect(subRip("").isEmpty)
        #expect(subRip("text\0") == [[Run("text")]], "a NUL some muxers end a block with")
    }

    @Test("SubRip's <i>, <b> and <u> kept, in any case, across lines and nested")
    func subRipStyles() {
        #expect(subRip("<i>one</i> two") == [[Run("one", .italic), Run(" two")]])
        #expect(subRip("<I>a\nb</I>") == [[Run("a", .italic)], [Run("b", .italic)]])
        #expect(subRip("<b>bold <u>both</u></b>") == [[
            Run("bold ", .bold), Run("both", [.bold, .underline])
        ]])
        #expect(subRip("<i>never closed") == [[Run("never closed", .italic)]])
        #expect(subRip("closed</i> never opened") == [[Run("closed never opened")]])
    }

    @Test("SubRip's font and strike tags and ASS's overrides in it are dropped; other <…> is text")
    func subRipDropped() {
        #expect(subRip("<font color=\"#ffff00\">yellow</font> and <s>struck</s>") == [[
            Run("yellow and struck")
        ]])
        #expect(subRip("{\\an8}At the top") == [[Run("At the top")]])
        #expect(subRip("{\\i1}ASS in SubRip{\\i0}") == [[Run("ASS in SubRip", .italic)]])
        #expect(subRip("Less <than> nothing, <3") == [[Run("Less <than> nothing, <3")]])
        #expect(subRip("<font color=x unclosed") == [[Run("<font color=x unclosed")]])
        #expect(subRip("{not an override}") == [[Run("{not an override}")]])
    }

    @Test("ASS: the text after eight fields, commas in it kept; a short block is taken whole")
    func assFields() {
        #expect(ass("Hello, world, again") == [[Run("Hello, world, again")]])
        #expect(SubtitleText.lines("no fields", format: .ass) == [[Run("no fields")]])
    }

    @Test("ASS's \\N breaks the line, \\n is a space, \\h a space that does not break")
    func assEscapes() {
        #expect(ass("one\\Ntwo") == [[Run("one")], [Run("two")]])
        #expect(ass("soft\\nbreak") == [[Run("soft break")]])
        #expect(ass("hard\\hspace") == [[Run("hard\u{A0}space")]])
        #expect(ass("back\\slash") == [[Run("back\\slash")]])
        #expect(ass("<i>not a tag here</i>") == [[Run("<i>not a tag here</i>")]])
    }

    @Test("ASS's \\i, \\b and \\u kept; a bare one, \\r and a style name go back to plain")
    func assStyles() {
        #expect(ass("{\\i1}Italic{\\i0} then {\\b1}bold{\\b0}") == [[
            Run("Italic", .italic), Run(" then "), Run("bold", .bold)
        ]])
        #expect(ass("{\\u1\\b700}heavy{\\b300}light{\\u}") == [[
            Run("heavy", [.bold, .underline]), Run("light", .underline)
        ]])
        #expect(ass("{\\i1\\b1}both{\\r}plain{\\i1}again{\\rSign}plain") == [[
            Run("both", [.italic, .bold]), Run("plain"), Run("again", .italic), Run("plain")
        ]])
        #expect(ass("{\\i1}a{\\i}b") == [[Run("a", .italic), Run("b")]])
    }

    @Test("ASS's other tags dropped, those that start like \\i, \\b, \\u or \\p among them")
    func assDropped() {
        #expect(ass("{\\pos(320,40)\\fad(200,200)\\an8}A sign") == [[Run("A sign")]])
        #expect(
            ass("{\\bord2\\blur3\\be1\\iclip(0,0,10,10)\\pbo5\\fnArial Black\\1c&H00FFFF&}x") == [
                [Run("x")]
            ]
        )
        #expect(
            ass("{\\t(0,500,\\i1\\b1)}animated") == [[Run("animated")]],
            "a transform's tags are skipped"
        )
        #expect(ass("{a comment}text") == [[Run("text")]])
        #expect(ass("{\\i1 never closed") == [[Run("{\\i1 never closed")]])
    }

    @Test("an ASS drawing's commands are not text, and a cue of a drawing alone has no lines")
    func assDrawing() {
        #expect(ass("{\\p1}m 0 0 l 100 0 100 100 0 100{\\p0}").isEmpty)
        #expect(ass("before{\\p2}m 0 0 l 5 5{\\p0} after") == [[Run("before after")]])
    }

    @Test("the format of each Matroska codec: SubRip, ASS and PGS read, and the rest not")
    func formats() {
        #expect(SubtitleFormat(matroskaCodecID: "S_TEXT/UTF8") == .subRip)
        #expect(SubtitleFormat(matroskaCodecID: "S_TEXT/ASS") == .ass)
        #expect(SubtitleFormat(matroskaCodecID: "S_TEXT/SSA") == .ass)
        #expect(SubtitleFormat(matroskaCodecID: "S_HDMV/PGS") == .pgs)
        for codec in ["S_VOBSUB", "S_TEXT/WEBVTT", "S_TEXT/USF", "S_KATE"] {
            #expect(SubtitleFormat(matroskaCodecID: codec) == nil, "\(codec)")
        }
    }
}
