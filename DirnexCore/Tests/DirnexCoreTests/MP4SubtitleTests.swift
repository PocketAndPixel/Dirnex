import Foundation
import Testing

@testable import DirnexCore

/// An MP4's and a MOV's subtitle lines (PLAN.md §M45 ▸ Slice 7): where the sample tables put them and
/// when, what their text and styles say, and a reader that reads a line when its time comes.
@Suite("MP4 subtitles")
struct MP4SubtitleTests {
    private static let second: Int64 = 1_000_000_000

    private func cues(_ file: MP4File, track: UInt32) throws -> [SubtitleCue] {
        var reader = MP4SubtitleReader(file: file, track: try #require(file.track(id: track)))
        return reader.cues(from: 0, to: .max)
    }

    private func text(_ cue: SubtitleCue) -> String {
        cue.lines.map { $0.map(\.text).joined() }.joined(separator: " / ")
    }

    @Test(
        "every line of the film's tracks, at its time, with its styles",
        arguments: ["ungrouped.mp4"]
    )
    func film(name: String) throws {
        let file = try MP4FileTests.fixture(name)
        #expect(try cues(file, track: 5) == [
            SubtitleCue(
                start: 2 * Self.second,
                end: 4 * Self.second,
                lines: [[SubtitleRun("Надпись на стене")]]
            )
        ])
        #expect(try cues(file, track: 6) == [
            SubtitleCue(
                start: Self.second, end: 3 * Self.second,
                lines: [[SubtitleRun("Русская", .italic), SubtitleRun(" строка")]]
            ),
            SubtitleCue(
                start: 4 * Self.second, end: 6 * Self.second,
                lines: [[SubtitleRun("Первая строка")], [SubtitleRun("вторая курсивом", .italic)]]
            ),
            SubtitleCue(
                start: 7 * Self.second,
                end: 20 * Self.second,
                lines: [[SubtitleRun("Долгая строка")]]
            )
        ])
        // The styles count characters, and the emoji before them is one.
        #expect(try cues(file, track: 7).last?.lines == [[
            SubtitleRun("🎬 "), SubtitleRun("Bold", .bold), SubtitleRun(" and "),
            SubtitleRun("underlined", .underline)
        ]])
        #expect(try cues(file, track: 8).map(text) == ["[DOOR CREAKS]"])
    }

    @Test(
        "FFmpeg's MP4, with edit lists, and its MOV, in QuickTime's own format, give the same lines"
    )
    func otherLayouts() throws {
        let film = try MP4FileTests.fixture("ungrouped.mp4")
        for name in ["lavf-grouped.mp4", "lavf-text.mov"] {
            let file = try MP4FileTests.fixture(name)
            for (track, same) in [(UInt32(4), UInt32(7)), (5, 6), (6, 5)] {
                let cues = try cues(file, track: track)
                #expect(
                    cues.map(\.start) == (try self.cues(film, track: same)).map(\.start),
                    "\(name) \(track)"
                )
                #expect(
                    cues.map(text) == (try self.cues(film, track: same)).map(text),
                    "\(name) \(track)"
                )
            }
        }
    }

    @Test("a stretch reads its own lines, once each, and a gap reads nothing")
    func reading() throws {
        let source = CountingByteSource(
            try FileByteSource(url: try MP4FileTests.url("ungrouped.mp4"))
        )
        let file = try MP4File(source: source)
        var reader = MP4SubtitleReader(file: file, track: try #require(file.track(id: 6)))
        let opened = source.reads.count
        #expect(
            reader.cues(from: 0, to: Self.second).isEmpty,
            "the line at 1 s is not in the stretch before it"
        )
        // A line's end is the first moment it does not show, so from there on it is not read.
        #expect(reader.cues(from: 6 * Self.second, to: 7 * Self.second).isEmpty)
        #expect(source.reads.count == opened)
        // Into the middle of a line, which began before the stretch.
        #expect(
            reader.cues(from: 5 * Self.second, to: 5 * Self.second + 1).map(\.start) == [
                4 * Self.second
            ]
        )
        #expect(source.reads.count == opened + 1)
        // Over everything, what is left, and then nothing.
        #expect(
            reader.cues(from: 0, to: 60 * Self.second).map(\.start) == [1, 7].map { $0 * Self.second }
        )
        #expect(source.reads.count == opened + 3)
        #expect(
            reader.cues(from: 0, to: 60 * Self.second).isEmpty && source.reads.count == opened + 3
        )
        #expect(
            reader.cues(from: 30 * Self.second, to: 40 * Self.second).isEmpty,
            "past the last line"
        )
        #expect(reader.cues(from: 2, to: 1).isEmpty)
    }

    // MARK: - The sample

    @Test("UTF-16 behind a mark, Mac OS Roman, a gap, and tags left as the text they are")
    func encodings() {
        func lines(_ sample: [UInt8]) -> [String] {
            MP4TimedText.lines(Data(sample)).map { $0.map(\.text).joined() }
        }
        #expect(lines(MP4TestWriter.sample([0xFE, 0xFF, 0x04, 0x14, 0x04, 0x30])) == ["Да"])
        #expect(lines(MP4TestWriter.sample([0xFF, 0xFE, 0x14, 0x04, 0x30, 0x04])) == ["Да"])
        // `0x8E` is é in Mac OS Roman, and no UTF-8 starts with it.
        #expect(lines(MP4TestWriter.sample([0x43, 0x61, 0x66, 0x8E])) == ["Café"])
        #expect(lines([0, 0]).isEmpty && lines([]).isEmpty && lines([0]).isEmpty)
        #expect(lines(MP4TestWriter.sample(" \n ")).isEmpty)
        #expect(lines(MP4TestWriter.sample("<i>Not</i> a {\\b1}tag")) == ["<i>Not</i> a {\\b1}tag"])
        #expect(
            lines(MP4TestWriter.sample("One\r\nTwo\rThree\nFour")) == ["One", "Two", "Three", "Four"]
        )
        // The length says more than there is.
        #expect(lines([0, 9] + Array("Cut".utf8)) == ["Cut"])
    }

    @Test("styles come from the style box, wherever it is, its runs kept inside the text")
    func styles() {
        let styled = MP4TestWriter.sample(
            Array("One two".utf8),
            MP4TestWriter.box("hlit", [0, 0, 0, 1]),
            MP4TestWriter.styles(
                [.init(0, 3, 1 | 2), .init(4, 90, 4), .init(5, 4, 1), .init(80, 90, 1)]
            )
        )
        #expect(MP4TimedText.lines(Data(styled)) == [[
            SubtitleRun("One", [.bold, .italic]), SubtitleRun(" "), SubtitleRun("two", .underline)
        ]])
        // A run across a line break goes on after it.
        let broken = MP4TestWriter.sample(
            Array("One\ntwo".utf8),
            MP4TestWriter.styles([.init(0, 7, 2)])
        )
        #expect(
            MP4TimedText.lines(Data(broken)) == [
                [SubtitleRun("One", .italic)],
                [SubtitleRun("two", .italic)]
            ]
        )
        // Cut short at every byte, it never reads past its end.
        for length in 0..<styled.count {
            _ = MP4TimedText.lines(Data(styled.prefix(length)))
        }
    }

    // MARK: - The tables

    private func track(_ samples: [(String, Int)], chunks: [Int]) -> MP4TestWriter.TextTrack {
        MP4TestWriter.TextTrack(
            samples: samples.map { (MP4TestWriter.sample($0.0), $0.1) },
            chunks: chunks
        )
    }

    private func read(_ track: MP4TestWriter.TextTrack) throws -> [SubtitleCue] {
        let file = try MP4File(source: DataByteSource(MP4TestWriter.file(track)))
        return try cues(file, track: UInt32(track.id))
    }

    @Test("several samples to a chunk, in 32-bit tables and 64-bit ones", arguments: [false, true])
    func chunks(isLong: Bool) throws {
        var track = track(
            [("A", 1500), ("", 500), ("Bee", 250), ("C", 750), ("Dee", 1000)],
            chunks: [2, 1, 2]
        )
        track.isLong = isLong
        let cues = try read(track)
        #expect(cues.map(text) == ["A", "Bee", "C", "Dee"])
        #expect(cues.map(\.start) == [0, 2_000_000_000, 2_250_000_000, 3_000_000_000])
        #expect(cues.map(\.end) == [1_500_000_000, 2_250_000_000, 3_000_000_000, 4_000_000_000])
    }

    @Test(
        "an edit list moves the lines: later by its empty edits, earlier by where its first edit starts"
    )
    func edits() throws {
        var track = track([("A", 1000), ("B", 1000)], chunks: [2])
        for isLong in [false, true] {
            track.isLong = isLong
            // 1 200 of the movie's 600 a second, then from tick 500 of the track's 1 000.
            track.edits = [(1200, -1), (1200, 500)]
            #expect(try read(track).map(\.start) == [1_500_000_000, 2_500_000_000], "long \(isLong)")
            track.edits = [(1200, 0)]
            #expect(try read(track).map(\.start) == [0, 1_000_000_000])
            track.edits = [(600, -1)]
            #expect(try read(track).map(\.start) == [1_000_000_000, 2_000_000_000])
        }
    }

    @Test(
        "tables that do not agree give the lines they can, and times past any clock stop at its end"
    )
    func broken() throws {
        var track = track([("A", 1000), ("B", 1000)], chunks: [2])
        // A chunk more than the table of sizes has samples for.
        track.chunks = [1]
        #expect(try read(track).map(text) == ["A"])
        track.chunks = [2]
        track.timescale = 0
        #expect(try read(track).isEmpty)
        track.timescale = 1
        track.samples = Array(repeating: (MP4TestWriter.sample("A"), 0xFFFF_FFFF), count: 6)
        track.chunks = [6]
        // 136 years a line: the third ends past what nanoseconds count, and the rest start there.
        let times = try read(track)
        #expect(times.map(\.start) == [0, 4_294_967_295, 8_589_934_590].map { $0 * Self.second })
        #expect(times.last?.end == .max)
    }

    // MARK: - The choice

    @Test("the film opens on the app's language's full track, else on the forced one for its sound")
    func atOpen() throws {
        let subtitles = try MP4FileTests.fixture("ungrouped.mp4").subtitles
        func opens(sound: String?, in language: String) -> UInt32? {
            SubtitleChoice.atOpen(subtitles, sound: sound, language: language)?.id
        }
        for sound in ["rus", "eng"] {
            #expect(opens(sound: sound, in: "ru") == 6, "the full one, not the forced one before it")
            #expect(opens(sound: sound, in: "en") == 7)
        }
        #expect(opens(sound: "rus", in: "de") == 5)
        #expect(opens(sound: "eng", in: "de") == nil)
    }

    @Test(
        "sounds that name two languages are a film's dubs, and those that name fewer play together"
    )
    func languages() throws {
        struct Sound: MediaSoundCandidate {
            let soundLanguage: String?
            var isDefault = false
            var isSecondarySound = false
            var name: String?
        }
        func areLanguages(_ codes: String?...) -> Bool {
            MediaSoundChoice.areLanguages(codes.map { Sound(soundLanguage: $0) })
        }
        #expect(areLanguages("rus", "rus", "eng"))
        #expect(!areLanguages("rus", "ru", "ru-RU"), "one language spelled three ways")
        #expect(!areLanguages("und", "eng"), "a microphone beside the system's sound")
        #expect(!areLanguages(nil, nil) && !areLanguages())
    }
}
