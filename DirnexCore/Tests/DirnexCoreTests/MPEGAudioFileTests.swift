import Foundation
import Testing

@testable import DirnexCore

/// An MP3's length and rate as the core reads them (PLAN.md §M46 ▸ Slice 2), on streams minted for each
/// way an encoder says them, or does not: `Xing` and `Info` with LAME's fields, Fraunhofer's `VBRI`, and
/// none at all.
@Suite("MPEG audio files")
struct MPEGAudioFileTests {
    typealias Writer = SoundTestWriter

    static func read(_ bytes: [UInt8]) throws -> MPEGAudioFile {
        try MPEGAudioFile(source: DataByteSource(Data(bytes)))
    }

    @Test("no header and one rate: timed by its size, the APEv2 and ID3v1 tags after it left out")
    func constantByItsSize() throws {
        let frames = (0..<10).flatMap { _ in Writer.mpegFrame() }
        let file = try Self.read(frames + Writer.apeTag() + Writer.id3v1(title: "x"))
        #expect(file.audioRange == 0..<4170)
        #expect(file.bitRate == 128_000)
        #expect(!file.isVariableBitRate)
        #expect(file.duration == 4170.0 * 8 / 128_000)
        #expect(file.encoder == nil)
    }

    @Test("no header and the rates differ: variable, timed by the frames' average length")
    func variableWithoutHeader() throws {
        let frames = (0..<10).flatMap { $0.isMultiple(of: 2) ? Writer.mpegFrame(rate: 9) : Writer.mpegFrame(
            rate: 5
        ) }
        let file = try Self.read(frames)
        #expect(file.isVariableBitRate)
        let seconds = 10.0 * 1152 / 44100
        #expect(abs((file.duration ?? 0) - seconds) < 1e-9)
        #expect(file.bitRate == Int((Double(frames.count) * 8 / seconds).rounded()))
    }

    @Test(
        "Xing with LAME's fields: the frames less the delay and padding, the rate over every frame, VBR"
    )
    func xing() throws {
        let first = Writer.writing(
            Writer.xing(frames: 20, bytes: 10000),
            into: Writer.mpegFrame(),
            at: 36
        )
        let file = try Self.read(first + Writer.mpegFrame() + Writer.mpegFrame())
        #expect(file.encoder == "LAME3.100")
        #expect(file.isVariableBitRate)
        #expect(file.duration == Double(20 * 1152 - 576 - 1000) / 44100)
        #expect(file.bitRate == Int((10000.0 * 8 * 44100 / (20 * 1152)).rounded()))
    }

    @Test("Info with LAME's constant method: the header's own rate")
    func info() throws {
        let header = Writer.xing("Info", frames: 20, bytes: 8340, method: 1, delay: 0, padding: 0)
        let first = Writer.writing(header, into: Writer.mpegFrame(), at: 36)
        let file = try Self.read(first + Writer.mpegFrame() + Writer.mpegFrame())
        #expect(!file.isVariableBitRate)
        #expect(file.bitRate == 128_000)
        #expect(file.duration == 20.0 * 1152 / 44100)
    }

    @Test("Xing from an encoder that is not LAME's: no delay or padding read from what follows")
    func xingWithoutLAME() throws {
        let header = Writer.xing(
            frames: 20,
            bytes: 10000,
            encoder: "OtherEnc",
            delay: 576,
            padding: 1000
        )
        let file = try Self.read(
            Writer.writing(header, into: Writer.mpegFrame(), at: 36) + Writer.mpegFrame()
                + Writer.mpegFrame()
        )
        #expect(file.encoder == "OtherEnc")
        #expect(file.duration == 20.0 * 1152 / 44100)
    }

    @Test("VBRI, 32 bytes in whatever the channels: its frames and bytes")
    func vbri() throws {
        let header = Array("VBRI".utf8) + [0, 1, 0, 0, 0, 50] + MP4TestWriter.be32(50000) + MP4TestWriter.be32(
            100
        )
        let first = Writer.writing(header, into: Writer.mpegFrame(mono: true), at: 36)
        let file = try Self.read(first + Writer.mpegFrame(mono: true) + Writer.mpegFrame(mono: true))
        #expect(file.isVariableBitRate)
        #expect(file.channels == 1)
        #expect(file.duration == 100.0 * 1152 / 44100)
        #expect(file.bitRate == Int((50000.0 * 8 * 44100 / (100 * 1152)).rounded()))
    }

    @Test("MPEG-2 at 22.05 kHz, mono: Xing nine bytes of side information in, 576 samples a frame")
    func mpeg2() throws {
        // MPEG-2 layer III, 64 kbit/s, 22.05 kHz, mono: 72 × 64000 / 22050 bytes.
        let frame = [0xFF, 0xF3, 0x80, 0xC0] + [UInt8](repeating: 0x55, count: 204)
        let header = Array("Xing".utf8) + MP4TestWriter.be32(1) + MP4TestWriter.be32(50)
        let file = try Self.read(Writer.writing(header, into: frame, at: 13) + frame + frame)
        #expect(file.sampleRate == 22050 && file.samplesPerFrame == 576)
        #expect(file.duration == 50.0 * 576 / 22050)
        #expect(file.layer == 3)
    }

    @Test(
        "bytes between the ID3v2 tag and the first frame, a lone header-like pattern among them, are passed over"
    )
    func junkBeforeFrames() throws {
        let tag = Writer.tag(version: 3, Writer.frame("TIT2", Writer.latin1("x")))
        let junk: [UInt8] = [0x00, 0xFF, 0xFB, 0x90, 0x00, 0x12]
        let file = try Self.read(
            tag + junk + Writer.mpegFrame() + Writer.mpegFrame() + Writer.mpegFrame()
        )
        #expect(file.audioRange.lowerBound == UInt64(tag.count + junk.count))
        #expect(try file.tags().title == "x")
    }

    @Test("a stream of two frames still reads: the run may end where the bytes do")
    func shortStream() throws {
        let file = try Self.read(Writer.mpegFrame() + Writer.mpegFrame())
        #expect(file.duration == 834.0 * 8 / 128_000)
    }
}
