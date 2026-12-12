import Foundation
import Testing

@testable import DirnexCore

/// Matroska's text subtitles as the player reads them (PLAN.md §M45 ▸ Slice 4): the tracks' formats and
/// flags, and each cue handed over with the clusters the picture is read from, never reading ahead for
/// one.
///
/// `lavf-subtitles.mkv` is FFmpeg's muxer's (`scripts/generate_subtitle_fixtures.py`): a picture every
/// 100 ms, and SubRip, ASS, a SubRip track forced by its name alone and an SDH one, each block a
/// `BlockGroup` with its `BlockDuration`, as every subtitle block on this Mac and its shares is.
@Suite("Matroska subtitles")
struct MatroskaSubtitleTests {
    private static let second: Int64 = 1_000_000_000

    private func fixture() throws -> MatroskaFile {
        let url = try #require(Bundle.module.url(
            forResource: "lavf-subtitles",
            withExtension: "mkv",
            subdirectory: "Fixtures/Matroska"
        ))
        return try MatroskaFile(source: FileByteSource(url: url))
    }

    /// The first line's text of each cue.
    private func texts(_ cues: [SubtitleCue]) -> [String] {
        cues.map { $0.lines.map { $0.map(\.text).joined() }.joined(separator: " / ") }
    }

    @Test("the fixture's tracks: formats, languages, and forced and SDH by flag or by name")
    func tracks() throws {
        let subtitles = try fixture().tracks.filter { $0.kind == .subtitle }
        #expect(subtitles.map(\.number) == [2, 3, 4, 5])
        #expect(subtitles.map(\.showableSubtitleFormat) == [.subRip, .ass, .subRip, .subRip])
        #expect(subtitles.map(\.language) == ["eng", "eng", "rus", "eng"])
        #expect(subtitles.map(\.isDefault) == [true, false, false, false])
        #expect(subtitles.map(\.isForced) == [false, false, false, false])
        #expect(subtitles.map(\.isForcedSubtitle) == [false, false, true, false])
        #expect(subtitles.map(\.isHearingImpaired) == [false, false, false, true])
        #expect(subtitles.map(\.isHearingImpairedSubtitle) == [false, false, false, true])
        #expect(subtitles.map(\.subtitleKind) == [.full, .full, .forced, .hearingImpaired])
    }

    @Test("a commentary by flag or by name, and a track named full")
    func commentaryAndFull() {
        func track(_ name: String?, isCommentary: Bool = false) -> MatroskaTrack {
            var track = MatroskaTrack()
            track.name = name
            track.isCommentary = isCommentary
            return track
        }
        #expect(track(nil, isCommentary: true).isCommentarySubtitle)
        #expect(track("Full, Commentary #1").isCommentarySubtitle)
        #expect(!track("Full").isCommentarySubtitle && !track(nil).isCommentarySubtitle)
        #expect(track("русские, полные").isNamedFullSubtitle && !track(nil).isNamedFullSubtitle)
    }

    /// Every cue of every subtitle track, read by pulling the picture alone and taking what came with
    /// it, with the time of the picture each was taken at.
    private func playThrough(_ file: MatroskaFile) throws -> [
        UInt64: [(cue: SubtitleCue, takenAt: Int64)]
    ] {
        let subtitles = file.tracks.filter { $0.showableSubtitleFormat != nil }
        var demuxer = MatroskaDemuxer(
            file: file,
            tracks: [try #require(file.track(number: 1))] + subtitles
        )
        var found: [UInt64: [(cue: SubtitleCue, takenAt: Int64)]] = [:]
        while let picture = try demuxer.next(track: 1) {
            for track in subtitles {
                let format = try #require(track.showableSubtitleFormat)
                for packet in demuxer.takeRead(track: track.number) {
                    guard let cue = SubtitleCue(packet, format: format) else { continue }
                    found[track.number, default: []].append((cue, picture.time))
                }
            }
        }
        return found
    }

    @Test("every cue arrives with the picture's clusters, no later than the picture of its start")
    func cues() throws {
        let found = try playThrough(fixture())
        #expect(found.mapValues { $0.map(\.cue.start) } == [
            2: [1, 4, 8, 10].map { $0 * Self.second },
            3: [1_500_000_000, 2 * Self.second, 6 * Self.second, 10 * Self.second],
            4: [3 * Self.second],
            5: [1 * Self.second]
        ])
        #expect(
            found[2]?.map(\.cue.end) == [3_000_000_000, 6_500_000_000, 9_000_000_000, 11_500_000_000]
        )
        for (track, cues) in found {
            for (cue, takenAt) in cues {
                #expect(takenAt <= cue.start, "track \(track) at \(cue.start)")
            }
        }
        #expect(texts(found[2]?.map(\.cue) ?? []) == [
            "First line / second in italics",
            "Bold and underlined, yellow",
            "At the top, which is dropped",
            "Less <than> nothing, <3"
        ])
        #expect(found[2]?.first?.cue.lines[1] == [SubtitleRun("second in italics", .italic)])
        #expect(found[2]?[1].cue.lines == [[
            SubtitleRun("Bold", .bold), SubtitleRun(" and "), SubtitleRun("underlined", .underline),
            SubtitleRun(", yellow")
        ]])
        // The drawing at 8 s has no text, so no cue; the style's bold and italics are dropped.
        #expect(texts(found[3]?.map(\.cue) ?? []) == [
            "Hello, world, / with commas",
            "A sign in its style",
            "Italic then bold",
            "Soft break and\u{A0}hard space"
        ])
        #expect(found[3]?[1].cue.lines == [[SubtitleRun("A sign in its style")]])
        #expect(texts(found[4]?.map(\.cue) ?? []) == ["Надпись на стене"])
    }

    @Test("after a seek, the cues still showing at the target come again, and none that ended")
    func seek() throws {
        let file = try fixture()
        let subtitles = file.tracks.filter { $0.showableSubtitleFormat != nil }
        var demuxer = MatroskaDemuxer(file: file, tracks: file.tracks)
        _ = try demuxer.next(track: 1)
        try demuxer.seek(to: 5 * Self.second, keyTrack: 1)
        for track in subtitles {
            #expect(demuxer.takeRead(track: track.number).isEmpty, "a seek empties what waited")
        }
        var picture = try #require(try demuxer.next(track: 1))
        #expect(picture.time == 0 && picture.isPreroll, "the cluster's first key frame")
        while picture.isPreroll {
            picture = try #require(try demuxer.next(track: 1))
        }
        #expect(picture.time == 5 * Self.second)
        var taken: [UInt64: [Int64]] = [:]
        for track in subtitles {
            taken[track.number] = demuxer.takeRead(track: track.number).map(\.time)
        }
        // The 5 s picture's cluster runs from 0 s: the cue at 4 s showing until 6.5 s comes again,
        // and the sign that ends at 5 s, the dialogue before it and the forced line do not.
        #expect(taken == [2: [4 * Self.second], 3: [], 4: [], 5: []])
    }

    @Test("taking reads nothing: before a pull nothing is there, and a track not played has none")
    func takingReadsNothing() throws {
        let file = try fixture()
        var demuxer = MatroskaDemuxer(file: file, tracks: file.tracks)
        #expect(demuxer.takeRead(track: 2).isEmpty)
        _ = try demuxer.next(track: 1)
        #expect(demuxer.takeRead(track: 2).count == 2, "the first cluster's two cues")
        #expect(demuxer.takeRead(track: 2).isEmpty, "taken once")
        var pictureOnly = MatroskaDemuxer(file: file, tracks: [try #require(file.track(number: 1))])
        _ = try pictureOnly.next(track: 1)
        #expect(pictureOnly.takeRead(track: 2).isEmpty)
    }

    @Test("a subtitle lasts its BlockDuration over a DefaultDuration; flags are read")
    func durationsAndFlags() throws {
        let tracks = MKV.tracks([
            MKV.track(1, type: 17, codec: "S_TEXT/UTF8", [
                EBMLWriter.uint(0x23E383, 1_000_000_000),
                EBMLWriter.uint(0x55AA, 1), EBMLWriter.uint(0x55AB, 1), EBMLWriter.uint(0x88, 0)
            ]),
            MKV.track(2, type: 17, codec: "S_TEXT/UTF8", [MKV.compression(algorithm: 2)]),
            MKV.track(3, type: 17, codec: "S_HDMV/PGS"),
            MKV.track(4, type: 17, codec: "S_TEXT/ASS", [EBMLWriter.uint(0xB9, 0)]),
            MKV.track(
                5,
                type: 17,
                codec: "S_TEXT/SSA",
                [MKV.compression(algorithm: 3, settings: [0x30])]
            )
        ])
        let file = try MatroskaFile(source: MKV.file([MKV.info(), tracks, MKV.cluster(time: 0, [
            MKV.blockGroup(track: 1, time: 100, frame: Array("a".utf8), duration: 2500),
            MKV.blockGroup(
                track: 5,
                time: 200,
                frame: Array(",0,Default,,0,0,0,,b".utf8),
                duration: 10
            )
        ])]))
        let first = try #require(file.track(number: 1))
        #expect(
            first.isForced && first.isForcedSubtitle && first.isHearingImpairedSubtitle && !first.isDefault
        )
        #expect(file.tracks.map(\.showableSubtitleFormat) == [.subRip, nil, .pgs, nil, .ass])
        var demuxer = MatroskaDemuxer(
            file: file,
            tracks: [first, try #require(file.track(number: 5))]
        )
        let packet = try #require(try demuxer.next(track: 1))
        #expect(packet.time == 100_000_000)
        #expect(packet.duration == 2_500_000_000)
        let stripped = try #require(demuxer.takeRead(track: 5).first)
        #expect(
            SubtitleCue(stripped, format: .ass)?.lines == [[SubtitleRun("b")]],
            "header stripping undone"
        )
    }

    @Test("the decoding demuxers hand a subtitle's packets through from the one underneath")
    func wrappersForward() throws {
        let packet = MediaPacket(
            track: 7, time: 0, duration: 1, data: Data("x".utf8),
            isKeyframe: true, frameCount: nil, isPreroll: false
        )
        let scripted = DTSDecodingDemuxerTests.Scripted(
            packets: [:], read: [7: [packet]], earlier: [7: [[packet], []]]
        )
        var dts = DTSDecodingDemuxer(scripted, decoding: [:])
        #expect(dts.takeRead(track: 7) == [packet])
        #expect(dts.takeRead(track: 7).isEmpty)
        #expect(dts.readEarlier(track: 7) == [packet])
        #expect(dts.readEarlier(track: 7) == [])
        #expect(dts.readEarlier(track: 7) == nil)
        var wma = WMADecodingDemuxer(scripted, decoding: [:])
        #expect(wma.takeRead(track: 7) == [packet])
        #expect(wma.readEarlier(track: 7) == [packet])
    }
}
