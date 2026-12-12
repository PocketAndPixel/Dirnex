import Foundation
import Testing

@testable import DirnexCore

/// A PGS display set drawn (PLAN.md §M45 ▸ Slice 8, docs/PGS-SUBTITLES.md): against FFmpeg's decode of a
/// whole file, and each rule the description gives on its own.
@Suite("PGS decoder")
struct PGSDecoderTests {
    private static let white: UInt32 = 0xFFFFFFFF
    /// A palette whose colours 1, 2 and 3 are white, black and grey, all solid.
    private static let palette = PGS.palette(0, [
        [1, 235, 128, 128, 255], [2, 16, 128, 128, 255], [3, 126, 128, 128, 255]
    ])
    private static let black: UInt32 = 0xFF000000
    private static let grey: UInt32 = 0xFF808080

    private static func url(_ name: String, _ kind: String) throws -> URL {
        try #require(
            Bundle.module.url(forResource: name, withExtension: kind, subdirectory: "Fixtures/PGS")
        )
    }

    /// `picture` as a whole frame of `width` by `height` pixels, each part over those before it.
    private func frame(_ picture: SubtitlePicture?, _ width: Int, _ height: Int) -> [UInt32] {
        var frame = [UInt32](repeating: 0, count: width * height)
        for part in picture?.parts ?? [] {
            for row in 0..<part.height where part.y + row < height {
                for column in 0..<part.width where part.x + column < width {
                    let pixel = part.pixels[row * part.width + column]
                    if pixel >> 24 > 0 {
                        frame[(part.y + row) * width + part.x + column] = pixel
                    }
                }
            }
        }
        return frame
    }

    /// Every set of the fixture's two tracks against what FFmpeg shows from it on. FFmpeg's colours are
    /// whole numbers before the opacity is applied here, and its matrix is in whole numbers too, so a level
    /// either way is rounding.
    @Test("both tracks of the fixture draw as FFmpeg draws them, to a level")
    func fixture() throws {
        let file = try MatroskaFile(source: FileByteSource(url: Self.url("pgs", "mkv")))
        let data = try Data(contentsOf: Self.url("pgs.frames", "deflate")) as NSData
        let expected = [UInt8](try data.decompressed(using: .zlib) as Data)
        var demuxer = MatroskaDemuxer(file: file, tracks: file.tracks)
        while try demuxer.next(track: 1) != nil {}
        var at = 0
        for (track, width, height, seconds) in [
            (UInt64(2), 640, 600, [1, 2, 3, 4, 5, 6, 7, 8]), (3, 320, 240, [2, 4])
        ] {
            var subtitles = PGSSubtitles()
            for packet in demuxer.takeRead(track: track) { subtitles.append(packet) }
            #expect(subtitles.count == seconds.count)
            for second in seconds {
                let cue = subtitles.cue(at: Int64(second) * 1_000_000_000)
                #expect(
                    cue.map(\.start) ?? Int64(second) * 1_000_000_000 == Int64(second) * 1_000_000_000
                )
                let drawn = frame(cue?.picture, width, height)
                var worst = 0
                for pixel in drawn {
                    let opacity = Int(expected[at + 3])
                    let blueGreenRed = (0..<3).map { (Int(expected[at + $0]) * opacity + 127) / 255 }
                    for (place, value) in (blueGreenRed + [opacity]).enumerated() {
                        worst = max(worst, abs(Int(pixel >> (8 * UInt32(place)) & 0xFF) - value))
                    }
                    at += 4
                }
                #expect(worst <= 1, "track \(track) at \(second) s")
            }
        }
        #expect(at == expected.count)
    }

    @Test("the runs: a pixel, clear ones short and long, coloured ones short and long")
    func runs() {
        let data: [UInt8] = [
            1, 0, 3, 0, 0x82, 2, 0, 0x40, 70, 0, 0xC0, 80, 3, 0, 0
        ]
        let pixels = PGSDecoder.pixels(data, width: 160, height: 1, colors: [0, 11, 22, 33])
        let expected: [(UInt32, Int)] = [(11, 1), (0, 3), (22, 2), (0, 70), (33, 80), (0, 4)]
        #expect(pixels == expected.flatMap { Array(repeating: $0.0, count: $0.1) })
    }

    @Test("a row ends where the data says: a short one is clear to its end, a long one is cut")
    func rows() {
        let data: [UInt8] = [1, 0, 0, 0, 0x86, 2, 0, 0, 0, 0, 1, 1, 1]
        let pixels = PGSDecoder.pixels(data, width: 3, height: 5, colors: [0, 7, 8])
        #expect(pixels == [7, 0, 0, 8, 8, 8, 0, 0, 0, 7, 7, 7, 0, 0, 0])
        #expect(
            PGSDecoder.pixels(data + [0, 0, 0, 0, 1, 1], width: 3, height: 3, colors: [0, 7, 8]).count == 9,
            "rows past the object's height are left"
        )
        for code in [[0], [0, 0x40], [0, 0x83], [0, 0xC1, 2]] as [[UInt8]] {
            #expect(
                PGSDecoder.pixels([1] + code, width: 3, height: 1, colors: [0, 7, 8]) == [7, 0, 0],
                "a code cut short"
            )
        }
    }

    @Test(
        "an object in parts is joined, and a part past its stated length or with no start is not taken"
    )
    func parts() throws {
        let shown = PGS.composition(showing: [PGS.Placed()])
        func pixels(_ segments: [[UInt8]]) -> [UInt32]? {
            PGS.picture(shown, of: [Self.palette] + segments)?.parts.first?.pixels
        }
        let first = PGS.object(size: (2, 2), total: 6, [1, 2])
        #expect(pixels([first, PGS.more([0, 0]), PGS.more([3, 1])])
            == [Self.white, Self.black, Self.grey, Self.white])
        #expect(pixels([first]) == [Self.white, Self.black, 0, 0], "what came is shown")
        #expect(pixels([first, PGS.more([0, 0, 3, 1, 1])]) == [Self.white, Self.black, 0, 0])
        #expect(pixels([PGS.more([1, 1])]) == nil)
        // Bytes that would read as a whole object's: a length, a size of 1 by 1, and a pixel.
        #expect(pixels([PGS.more([0, 0, 5, 0, 1, 0, 1, 1])]) == nil)
        #expect(pixels([PGS.object(size: (0, 2), [1])]) == nil)
        #expect(
            pixels([first, PGS.object(size: (1, 1), [3])]) == [Self.grey],
            "sent again, it starts over"
        )
    }

    @Test("a crop shows its part of the object alone, at the place given")
    func crop() throws {
        let object = PGS.object(size: (3, 3), [1, 1, 1, 0, 0, 1, 2, 3, 0, 0, 1, 3, 2])
        func part(_ crop: [Int]) -> SubtitlePicture.Part? {
            PGS.picture(
                PGS.composition(showing: [PGS.Placed(x: 10, y: 20, crop: crop)]),
                of: [Self.palette, object]
            )?.parts.first
        }
        let cropped = try #require(part([1, 1, 2, 2]))
        #expect((cropped.x, cropped.y) == (10, 20))
        #expect((cropped.width, cropped.height) == (2, 2))
        #expect(cropped.pixels == [Self.black, Self.grey, Self.grey, Self.black])
        let edge = try #require(part([2, 2, 50, 50]))
        #expect((edge.width, edge.height) == (1, 1), "held inside the object")
        #expect(edge.pixels == [Self.black])
        #expect(part([3, 0, 1, 1]) == nil)
        #expect(part([0, 0, 0, 3]) == nil)
    }

    @Test(
        "an object placed outside the frame or larger than it is left out, and the other one shows"
    )
    func outside() throws {
        let segments = [
            Self.palette, PGS.object(0, size: (1, 1), [1]), PGS.object(1, size: (9, 1), [2])
        ]
        func objects(_ placed: [PGS.Placed]) -> Int? {
            PGS.picture(PGS.composition(size: (8, 8), showing: placed), of: segments)?.parts.count
        }
        #expect(objects([PGS.Placed(x: 7, y: 7)]) == 1)
        #expect(objects([PGS.Placed(x: 8), PGS.Placed(y: 1)]) == 1)
        #expect(objects([PGS.Placed(y: 8)]) == nil)
        #expect(objects([PGS.Placed(object: 1), PGS.Placed()]) == 1)
        #expect(objects([PGS.Placed(object: 5)]) == nil, "never sent")
        #expect(objects([PGS.Placed(), PGS.Placed(y: 1), PGS.Placed(y: 2)]) == 2, "two at most")
    }

    @Test("a colour the palette leaves out is clear, and a later palette adds to the one before")
    func palettes() {
        let object = PGS.object(size: (3, 1), [1, 2, 9])
        let shown = PGS.composition(showing: [PGS.Placed()])
        func pixels(_ palettes: [[UInt8]]) -> [UInt32]? {
            PGS.picture(shown, of: palettes + [object])?.parts.first?.pixels
        }
        #expect(pixels([Self.palette]) == [Self.white, Self.black, 0])
        #expect(
            pixels([Self.palette, PGS.palette(0, [[2, 235, 128, 128, 255], [9, 16, 128, 128, 255]])])
                == [Self.white, Self.white, Self.black]
        )
        #expect(pixels([]) == nil, "no palette")
        #expect(pixels([PGS.palette(1)]) == nil, "the palette of another number")
    }

    @Test("a colour's matrix goes by the frame: BT.601 up to 576 rows, BT.709 above")
    func matrix() {
        // Pure red and pure blue by BT.601's weights, and half of each by its opacity.
        let red = PGSColor(luma: 81, redDifference: 240, blueDifference: 90, opacity: 255)
        #expect(red.pixel(isStandardDefinition: true) >> 8 == 0xFFFE00)
        #expect(red.pixel(isStandardDefinition: false) == 0xFFFF1800)
        let half = PGSColor(luma: 235, redDifference: 128, blueDifference: 128, opacity: 128)
        #expect(half.pixel(isStandardDefinition: true) == 0x80808080, "multiplied by the opacity")
        #expect(PGSColor.clear.pixel(isStandardDefinition: false) == 0)
        for (height, isStandard) in [(576, true), (577, false)] {
            let picture = PGS.picture(
                PGS.composition(size: (720, height), showing: [PGS.Placed()]),
                of: [PGS.palette(0, [[1, 81, 240, 90, 255]]), PGS.object(size: (1, 1), [1])]
            )
            #expect(picture?.parts.first?.pixels == [red.pixel(isStandardDefinition: isStandard)])
        }
    }

    @Test("an epoch holds 8 palettes and 64 objects, and one already held can still be sent again")
    func limits() {
        func shows(_ object: Int, palette: UInt8, resending: [[UInt8]] = []) -> UInt32? {
            var segments = (0...UInt8(PGSDecoder.paletteLimit)).map { PGS.palette($0) }
            segments += (0...PGSDecoder.objectLimit).map { PGS.object($0, size: (1, 1), [1]) }
            return PGS.picture(
                PGS.composition(palette: palette, showing: [PGS.Placed(object: object)]),
                of: segments + resending
            )?.parts.first?.pixels.first
        }
        #expect(shows(63, palette: 7) == Self.white)
        #expect(shows(64, palette: 7) == nil)
        #expect(shows(63, palette: 8) == nil)
        #expect(
            shows(0, palette: 0, resending: [Self.palette, PGS.object(size: (1, 1), [2])]) == Self.black
        )
    }

    @Test(
        "a block's segments: a type not known is passed over, a length past the end ends the reading"
    )
    func segments() {
        let block = PGS.palette() + PGS.segment(0x42, [1, 2, 3]) + PGS.end + [0x14, 0, 9, 1]
        #expect(PGSSegment.segments(of: Data(block)).map(\.kind) == [.palette, .end])
        #expect(PGSSegment.segments(of: Data([9, 9] + block)[2...]).count == 2, "a slice")
        #expect(PGSSegment.segments(of: Data()).isEmpty)
    }

    @Test(
        "a composition cut short is none before its count of objects, and leaves out an object after it"
    )
    func compositions() throws {
        let body = Array(
            PGS.composition(
                3,
                showing: [PGS.Placed(x: 5), PGS.Placed(object: 1, crop: [1, 2, 3, 4])]
            )
            .dropFirst(3)
        )
        let whole = try #require(PGSComposition(body))
        #expect(whole.number == 3)
        #expect(whole.startsAfresh)
        #expect(whole.placements.map(\.x) == [5, 0])
        #expect(whole.placements.last?.crop == PGSComposition.Crop(x: 1, y: 2, width: 3, height: 4))
        #expect(PGSComposition(Array(body.dropLast()))?.placements.count == 1)
        #expect(PGSComposition(Array(body[..<11]))?.placements.isEmpty == true)
        #expect(PGSComposition(Array(body[..<10])) == nil)
        for (state, isFresh) in [(UInt8(0x80), true), (0x40, true), (0xC0, true), (0, false)] {
            let composition = PGSComposition(Array(PGS.composition(state: state).dropFirst(3)))
            #expect(composition?.startsAfresh == isFresh)
        }
    }
}
