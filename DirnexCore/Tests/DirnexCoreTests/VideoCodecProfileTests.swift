import Foundation
import Testing

@testable import DirnexCore

/// An `hvcC` record around the parameter sets x265 wrote into `lavf-hevc-hdr.mp4`
/// (`scripts/generate_media_details_fixtures.py`): Main 10 at level 1, 4:2:0, 10 bits, HDR10's colour.
enum HEVCRecordFixture {
    static let videoParameters = bytes("40010c01ffff02200000030090000003000003001e959809")
    static let sequenceParameters = bytes(
        "42010102200000030090000003000003001ea020829f6d96566b932bc05a84880482000007d20000bb8010"
    )
    static let pictureParameters = bytes("4401c173d089")

    /// The record x265's parameter sets come in, its head saying what they say unless told otherwise:
    /// the level in byte 12 and the luma bit depth in byte 17, as two WEB-DL releases get them wrong.
    static func record(level: UInt8 = 0x1E, depth: UInt8 = 0xFA, withSets: Bool = true) -> [UInt8] {
        let head: [UInt8] = [
            0x01, 0x02, 0x20, 0x00, 0x00, 0x00, 0x90, 0x00, 0x00, 0x00, 0x00, 0x00, level,
            0xF0, 0x00, 0xFC, 0xFD, depth, 0xFA, 0x00, 0x00, 0x0F, withSets ? 3 : 0
        ]
        guard withSets else { return head }
        let sets = [(32, videoParameters), (33, sequenceParameters), (34, pictureParameters)]
        return head + sets.flatMap { type, unit in
            [UInt8(0x80 | type), 0, 1] + MP4TestWriter.be16(unit.count) + unit
        }
    }

    static func bytes(_ hex: String) -> [UInt8] {
        stride(from: 0, to: hex.count, by: 2).map { offset in
            let start = hex.index(hex.startIndex, offsetBy: offset)
            return UInt8(hex[start..<hex.index(start, offsetBy: 2)], radix: 16) ?? 0
        }
    }
}

@Suite("Video codec profiles")
struct VideoCodecProfileTests {
    @Test(
        "H.264: Constrained Baseline by its flag, level 1b two ways, and High 10's depth after its sets"
    )
    func avc() {
        let baseline = VideoCodecProfile.read(
            codec: "H.264",
            configuration: Data([1, 66, 0xC0, 30, 0xFF, 0xE0, 0])
        )
        #expect(baseline == VideoCodecProfile(profile: "Constrained Baseline", level: "3"))
        let main = VideoCodecProfile.read(
            codec: "H.264",
            configuration: Data([1, 77, 0x10, 11, 0xFF, 0xE0, 0])
        )
        #expect(main?.level == "1b")
        let high = VideoCodecProfile.read(
            codec: "H.264",
            configuration: Data([1, 100, 0, 9, 0xFF, 0xE0, 0])
        )
        #expect(high?.level == "1b")
        let tenBit = Data([1, 110, 0, 51, 0xFF, 0xE0, 0, 0xFD, 0xFA, 0xFA, 0])
        #expect(
            VideoCodecProfile.read(codec: "H.264", configuration: tenBit)
                == VideoCodecProfile(profile: "High 10", level: "5.1", bitDepth: 10)
        )
        // Reserved bits that are not ones are not a depth.
        let unmarked = Data([1, 100, 0, 40, 0xFF, 0xE0, 0, 0x01, 0x02, 0x02, 0])
        #expect(VideoCodecProfile.read(codec: "H.264", configuration: unmarked)?.bitDepth == nil)
    }

    @Test(
        "HEVC: the sequence parameter set before the record's head, with the transfer only it gives"
    )
    func hevc() {
        let honest = VideoCodecProfile.read(
            codec: "HEVC",
            configuration: Data(HEVCRecordFixture.record())
        )
        #expect(
            honest == VideoCodecProfile(profile: "Main 10", level: "1", bitDepth: 10, transfer: 16)
        )
        let wrongHead = HEVCRecordFixture.record(level: 0x5A, depth: 0xF8)
        #expect(VideoCodecProfile.read(codec: "HEVC", configuration: Data(wrongHead)) == honest)
        // With its sets in band the record's head is all there is.
        let bare = HEVCRecordFixture.record(level: 0x99, withSets: false)
        #expect(
            VideoCodecProfile.read(codec: "HEVC", configuration: Data(bare))
                == VideoCodecProfile(profile: "Main 10", level: "5.1", bitDepth: 10)
        )
    }

    @Test("HEVC's sequence parameter set: profile, level, 4:2:0 at 10 bits, and BT.2020 with PQ")
    func hevcSequence() throws {
        let sequence = try #require(HEVCSequenceParameters(record: Data(HEVCRecordFixture.record())))
        #expect(sequence.profile == 2)
        #expect(sequence.level == 30)
        #expect(sequence.chromaFormat == 1)
        #expect(sequence.bitDepthLuma == 10)
        #expect(sequence.primaries == 9 && sequence.transfer == 16 && sequence.matrix == 9)
        #expect(HEVCSequenceParameters(unit: Data(HEVCRecordFixture.pictureParameters)) == nil)
        #expect(
            HEVCSequenceParameters(record: Data(HEVCRecordFixture.record(withSets: false))) == nil
        )
    }

    @Test("a parameter set cut short gives no profile rather than a wrong one")
    func hevcCutShort() {
        let units = HEVCRecordFixture.sequenceParameters
        for length in [2, 8, 16] {
            #expect(
                HEVCSequenceParameters(unit: Data(units.prefix(length))) == nil,
                "\(length) bytes"
            )
        }
    }

    @Test("AV1: profile, level and depth from av1C")
    func av1() {
        #expect(
            VideoCodecProfile.read(codec: "AV1", configuration: Data([0x81, 0x08, 0x4C, 0]))
                == VideoCodecProfile(profile: "Main", level: "4.0", bitDepth: 10)
        )
        #expect(
            VideoCodecProfile.read(codec: "AV1", configuration: Data([0x81, 0x4D, 0x6C, 0]))
                == VideoCodecProfile(profile: "Professional", level: "5.1", bitDepth: 12)
        )
        #expect(
            VideoCodecProfile.read(codec: "AV1", configuration: Data([0x81, 0x1F, 0, 0]))?.level == nil
        )
    }

    @Test("MPEG-2: Main at Main from the sequence extension, and 4:2:2 behind its escape")
    func mpeg2() {
        let header: [UInt8] = [0, 0, 1, 0xB3, 0x2D, 0x02, 0x40, 0x33, 0xFF, 0xFF, 0xE0, 0x18]
        #expect(
            VideoCodecProfile.read(
                codec: "MPEG-2",
                configuration: Data(header + [0, 0, 1, 0xB5, 0x14, 0x8A, 0, 1])
            )
                == VideoCodecProfile(profile: "Main", level: "Main", bitDepth: 8)
        )
        #expect(
            VideoCodecProfile.read(
                codec: "MPEG-2",
                configuration: Data(header + [0, 0, 1, 0xB5, 0x18, 0x5A, 0, 1])
            )
                == VideoCodecProfile(profile: "4:2:2", level: "Main", bitDepth: 8)
        )
        #expect(VideoCodecProfile.read(codec: "MPEG-2", configuration: Data(header)) == nil)
    }

    @Test("a codec with no record read here, or no record, says nothing")
    func others() {
        #expect(VideoCodecProfile.read(codec: "VP9", configuration: Data([1, 2, 3, 4])) == nil)
        #expect(VideoCodecProfile.read(codec: "H.264", configuration: nil) == nil)
        #expect(VideoCodecProfile.read(codec: "H.264", configuration: Data([1, 100])) == nil)
    }
}

@Suite("AAC configuration")
struct AACAudioConfigurationTests {
    /// `fields` as big-endian bit fields of the given widths, padded to whole bytes.
    static func pack(_ fields: [(value: Int, bits: Int)]) -> Data {
        var bits: [Bool] = []
        for (value, width) in fields {
            bits += (0..<width).map { value >> (width - 1 - $0) & 1 == 1 }
        }
        bits += Array(repeating: false, count: (8 - bits.count % 8) % 8)
        return Data(stride(from: 0, to: bits.count, by: 8).map { start in
            bits[start..<start + 8].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) }
        })
    }

    @Test("LC at 48 kHz in stereo, the commonest there is")
    func lowComplexity() throws {
        let config = try #require(AACAudioConfiguration(Data([0x11, 0x90])))
        #expect(config.objectType == 2)
        #expect(config.profileName == "LC")
        #expect(config.sampleRate == 48000 && config.outputSampleRate == 48000)
        #expect(config.channels == 2)
    }

    @Test(
        "HE-AAC plays at its extension's rate, and v2's parametric stereo plays one channel as two"
    )
    func highEfficiency() throws {
        let version1 = try #require(AACAudioConfiguration(Data([0x2B, 0x11, 0x88, 0x00])))
        #expect(version1.profileName == "HE-AAC")
        #expect(version1.sampleRate == 24000 && version1.outputSampleRate == 48000)
        #expect(version1.channels == 2)
        let version2 = try #require(AACAudioConfiguration(Data([0xEB, 0x09, 0x88, 0x00])))
        #expect(version2.profileName == "HE-AAC v2")
        #expect(version2.outputSampleRate == 48000)
        #expect(version2.channels == 2)
    }

    @Test("a rate written out in 24 bits, an object type past 31, and 7.1's channel configuration")
    func escapes() throws {
        let explicit = try #require(
            AACAudioConfiguration(Self.pack([(2, 5), (15, 4), (12345, 24), (1, 4)]))
        )
        #expect(explicit.sampleRate == 12345 && explicit.channels == 1)
        let extended = try #require(
            AACAudioConfiguration(Self.pack([(31, 5), (10, 6), (3, 4), (7, 4)]))
        )
        #expect(extended.objectType == 42)
        #expect(extended.profileName == "xHE-AAC")
        #expect(extended.channels == 8)
        #expect(AACAudioConfiguration(Data([0x11])) == nil)
    }
}

@Suite("Media details model")
struct MediaDetailsModelTests {
    @Test("a ratio near a usual one is named by it; any other is a number")
    func aspectRatio() throws {
        let wide = try #require(
            VideoDetails(width: 1920, height: 1080).aspectRatio?.wholeNumbers
        )
        #expect(wide == (16, 9))
        let cropped = try #require(
            VideoDetails(width: 1916, height: 1080).aspectRatio?.wholeNumbers
        )
        #expect(cropped == (16, 9))
        #expect(VideoDetails(width: 1920, height: 800).aspectRatio?.wholeNumbers == nil)
        #expect(
            VideoDetails(width: 1998, height: 1080).aspectRatio?.wholeNumbers == nil,
            "1.85:1"
        )
        var anamorphic = VideoDetails(width: 720, height: 576)
        anamorphic.pixelAspectRatio = .init(horizontal: 16, vertical: 15)
        let shown = try #require(anamorphic.aspectRatio?.wholeNumbers)
        #expect(shown == (4, 3))
        let portrait = try #require(
            VideoDetails(width: 1080, height: 1920).aspectRatio?.wholeNumbers
        )
        #expect(portrait == (9, 16))
        #expect(VideoDetails(width: 0, height: 0).aspectRatio == nil)
    }

    @Test("the overall bit rate is the file's bytes over its length")
    func overallBitRate() {
        #expect(
            MediaDetails(container: .matroska, duration: 8).overallBitRate(fileSize: 1_000_000) == 1_000_000
        )
        #expect(MediaDetails(container: .matroska).overallBitRate(fileSize: 1_000_000) == nil)
        #expect(MediaDetails(container: .matroska, duration: 0).overallBitRate(fileSize: 1) == nil)
    }
}
