import Foundation
import Testing

@testable import DirnexCore

/// Get Info's sound details as the core reads them (PLAN.md §M46 ▸ Slice 2), against fixtures FFmpeg 9.1
/// and LAME 4.0 wrote (`scripts/generate_sound_details_fixtures.py`), whose every value here is
/// `ffprobe`'s, and `mpg123-id3dump`'s for the ID3 tags.
///
/// The readers were also run over the 1 157 FLAC files and 67 MP3s on the development Mac and its share
/// on 2026-12-16 and compared with `ffprobe` field by field; the differences left are PLAN.md's.
@Suite("Sound details")
struct SoundDetailsTests {
    static func url(_ name: String) throws -> URL {
        try #require(
            Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures/Sound")
        )
    }

    static func details(_ name: String) throws -> MediaDetails {
        try MediaDetails(source: FileByteSource(url: url(name)))
    }

    static func pictureBytes(_ picture: MediaPicture, in name: String) throws -> Data {
        try picture.data(from: FileByteSource(url: url(name)))
    }

    static let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

    // MARK: - FLAC

    @Test(
        "FLAC: 24-bit stereo at 48 kHz, every tag, the Russian title, the vendor and a PNG front cover"
    )
    func flac() throws {
        let details = try Self.details("lavf-tagged.flac")
        #expect(details.container == .flac)
        #expect(details.duration == 0.25)
        #expect(details.title == "Третий трек")
        #expect(details.muxingApp == "ffmpeg", "the vendor string FFmpeg writes when bit-exact")
        #expect(details.writingApp == nil)
        let track = try #require(details.tracks.first)
        #expect(details.tracks.count == 1)
        #expect([track.codec] == ["FLAC"] && track.kind == .audio)
        #expect(track.audio == AudioDetails(channels: 2, sampleRate: 48000, bitDepth: 24))
        let tags = details.tags
        #expect(tags.artist == "The Example Ensemble")
        #expect(tags.album == "Example Album")
        #expect(tags.albumArtist == "Various Examples")
        #expect(
            [tags.trackNumber, tags.trackCount, tags.discNumber, tags.discCount] == [3, 12, 1, 2]
        )
        #expect(tags.date == "2024-05-17")
        #expect(tags.genre == "Chamber Music")
        #expect(tags.composer == "A. Composer")
        #expect(tags.comment == "Made for Dirnex's tests")
        #expect(tags.copyright == "2024 Example Records")
        #expect(tags.other == [MediaTagEntry(name: "ISRC", value: "XX0000000001")])
        let cover = try #require(tags.pictures.first)
        #expect(cover.type == MediaPicture.frontCover)
        #expect(cover.mimeType == "image/png")
        #expect(
            cover.description == nil,
            "FFmpeg leaves it empty; ffprobe's \"Cover (front)\" names the type"
        )
        #expect(cover.width == 16 && cover.height == 16)
        let bytes = try Self.pictureBytes(cover, in: "lavf-tagged.flac")
        #expect(bytes.count == 344)
        #expect(bytes.starts(with: Self.pngMagic))
    }

    @Test("FLAC: the sound's rate leaves the metadata and the cover out")
    func flacRate() throws {
        let source = try FileByteSource(url: Self.url("lavf-tagged.flac"))
        let file = try FLACFile(source: source)
        #expect(file.totalSamples == 12000)
        #expect(file.hasChecksum)
        let audio = Double(source.length - file.audioStart)
        #expect(file.audioBitRate == Int((audio * 8 / 0.25).rounded()))
        #expect(file.audioStart > 344, "after the cover")
    }

    @Test(
        "FLAC behind an ID3v2 tag, as some rippers write it: the same details, the cover found where it moved"
    )
    func flacBehindID3() throws {
        let original = try [UInt8](Data(contentsOf: Self.url("lavf-tagged.flac")))
        let tag = SoundTestWriter.tag(
            version: 3,
            SoundTestWriter.frame("TIT2", SoundTestWriter.latin1("ignored"))
                + [UInt8](repeating: 0, count: 64)
        )
        let source = DataByteSource(Data(tag + original))
        let details = try MediaDetails(source: source)
        #expect(details.container == .flac)
        #expect(details.title == "Третий трек", "the comments, not the tag in front")
        let cover = try #require(details.tags.pictures.first)
        #expect(try cover.data(from: source).starts(with: Self.pngMagic))
        #expect(MediaContainer.sniff(Data(tag + original)) == nil, "the sniff sees only the tag")
    }

    // MARK: - MP3

    @Test(
        "MP3 from FFmpeg: constant 128 kbit/s mono, an Info header, ID3v2.4 in UTF-8, and ID3v1 adding nothing"
    )
    func lavfMP3() throws {
        let details = try Self.details("lavf-cbr.mp3")
        #expect(details.container == .mpegAudio)
        #expect(
            details.duration == 0.25,
            "Info's frames, less the delay and padding its LAME fields give"
        )
        #expect(details.muxingApp == "Lavf lame", "what FFmpeg writes in LAME's name when bit-exact")
        #expect(details.writingApp == nil, "no TSSE when bit-exact")
        let track = try #require(details.tracks.first)
        #expect(track.codec == "MP3")
        #expect(track.bitRate == 128_000)
        #expect(track.isVariableBitRate == false)
        #expect(track.audio == AudioDetails(channels: 1, sampleRate: 44100))
        let tags = details.tags
        #expect(tags.title == "Track Three")
        #expect([tags.trackNumber, tags.trackCount] == [7, 9])
        #expect(tags.date == "2024-05-17")
        #expect(tags.genre == "Ambient")
        #expect(tags.albumArtist == "Various Examples")
        #expect(tags.copyright == "2024 Example Records")
        #expect(tags.other.isEmpty, "ID3v1's copies of the fields are dropped, not listed")
    }

    @Test(
        "MP3 from LAME: VBR at ffprobe's 66 707 bit/s, ID3v2.3 in UTF-16, genre (24), TXXX, TLEN and a JPEG"
    )
    func lameMP3() throws {
        let details = try Self.details("lame-vbr.mp3")
        #expect(details.duration == 0.25)
        #expect(details.muxingApp == "LAME4.0")
        #expect(details.writingApp == "LAME 64bits version 4.0 (https://lame.sourceforge.io)")
        let track = try #require(details.tracks.first)
        #expect(track.bitRate == 66707)
        #expect(track.isVariableBitRate == true)
        #expect(track.audio == AudioDetails(channels: 2, sampleRate: 44100))
        let tags = details.tags
        #expect(tags.title == "Track Five")
        #expect([tags.trackNumber, tags.trackCount] == [5, 10])
        #expect(tags.date == "2023")
        #expect(tags.genre == "Soundtrack")
        #expect(tags.comment == "LAME's own")
        #expect(tags.albumArtist == "Various Examples")
        #expect(tags.other == [
            MediaTagEntry(name: "CATALOGNUMBER", value: "EX-0001"),
            MediaTagEntry(name: "LENGTH", value: "250")
        ])
        let cover = try #require(tags.pictures.first)
        #expect(cover.type == 0, "LAME files its cover as 'other', as mpg123 reads it")
        #expect(cover.mimeType == "image/jpeg")
        let bytes = try Self.pictureBytes(cover, in: "lame-vbr.mp3")
        #expect(bytes.count == 462)
        #expect(bytes.starts(with: [0xFF, 0xD8, 0xFF]))
    }

    // MARK: - M4A

    @Test("M4A: AAC at ffprobe's rate, iTunes' items, trkn and disk, and a PNG covr")
    func m4a() throws {
        let details = try Self.details("lavf-tagged.m4a")
        #expect(details.container == .mpeg4)
        #expect(details.title == "Track Three")
        let track = try #require(details.tracks.first)
        #expect(track.codec == "AAC")
        #expect(track.bitRate == 54321)
        let tags = details.tags
        #expect(tags.artist == "The Example Ensemble")
        #expect(tags.album == "Example Album")
        #expect(tags.albumArtist == "Various Examples")
        #expect(
            [tags.trackNumber, tags.trackCount, tags.discNumber, tags.discCount] == [3, 12, 1, 2]
        )
        #expect(tags.date == "2024-05-17")
        #expect(tags.genre == "Chamber Music")
        #expect(tags.composer == "A. Composer")
        #expect(tags.comment == "Made for Dirnex's tests")
        #expect(tags.copyright == "2024 Example Records")
        #expect(tags.other.isEmpty)
        let cover = try #require(tags.pictures.first)
        #expect(cover.type == nil && cover.mimeType == "image/png")
        let bytes = try Self.pictureBytes(cover, in: "lavf-tagged.m4a")
        #expect(bytes.count == 344 && bytes.starts(with: Self.pngMagic))
    }

    // MARK: - Containers

    @Test(
        "fLaC names FLAC; an ID3 tag names nothing, since what follows it may be past the bytes read"
    )
    func sniff() throws {
        let flac = try Data(contentsOf: Self.url("lavf-tagged.flac"))
        #expect(MediaContainer.sniff(flac.prefix(MediaContainer.sniffLength)) == .flac)
        let mp3 = try Data(contentsOf: Self.url("lame-vbr.mp3"))
        #expect(MediaContainer.sniff(mp3.prefix(MediaContainer.sniffLength)) == nil)
        #expect(MediaContainer.flac.displayName == "FLAC")
        #expect(MediaContainer.mpegAudio.displayName == "MPEG Audio")
        #expect(
            MediaContainer(fileExtension: "flac") == nil,
            "AVFoundation plays it, so it is no card's"
        )
    }

    @Test("bytes that are no container and no MPEG audio are unreadable, not misread")
    func notSound() {
        let text = DataByteSource(Data(String(repeating: "hello, world\n", count: 400).utf8))
        #expect(throws: MediaDetailsError.unreadable(nil)) { try MediaDetails(source: text) }
        #expect(throws: MPEGAudioError.noFrames) { try MPEGAudioFile(source: text) }
    }
}
