import Foundation

public enum MPEGAudioError: Error, Equatable, Sendable {
    /// No run of frames where the sound should start.
    case noFrames
}

/// An MP3, or an MP2 or MP1, as a file of its own (PLAN.md §M46 ▸ Slice 2): its tags at either end, its
/// first frame, and the header an encoder writes into that frame to say how long the stream is.
///
/// **The length comes from that header where there is one.** LAME writes `Info` into a constant-rate
/// stream's first frame and `Xing` into a variable one's, each counting the frames after it, and
/// Fraunhofer's encoders write `VBRI`. A stream with none of them is timed by its size: at its first
/// frame's rate when the frames read agree on one, and from their average length when they do not. On
/// the share, 47 of 67 MP3s have none (probed 2026-12-16).
///
/// The sound starts after the ID3v2 tag, and not always at once: four files there have bytes between
/// the two, so the first frame is the first of three that follow one another. It ends before an ID3v1
/// tag and an APEv2 tag.
public struct MPEGAudioFile: Sendable {
    /// 1, 2 or 3.
    public var layer: Int
    public var sampleRate: Int
    public var channels: Int
    /// Samples per channel in a frame: 1152 for MPEG-1's layer III, 576 for MPEG-2's.
    public var samplesPerFrame: Int
    /// The length in seconds.
    public var duration: Double?
    /// The sound's bits a second, its tags left out: the rate for a constant one, the average for a
    /// variable one.
    public var bitRate: Int?
    public var isVariableBitRate: Bool
    /// The encoder the frame's header names, "LAME3.100" or FFmpeg's "Lavc60.31".
    public var encoder: String?
    /// Where the frames are.
    public var audioRange: Range<UInt64>
    var id3v2: ID3v2Tag?
    var id3v1: ID3v1Tag?

    /// How far past the ID3v2 tag the first frame is looked for.
    private static let searchLength = 64 * 1024
    /// How many frames after the first are read for a rate, where the stream's own header says none.
    private static let sampledFrames = 30

    public init(source: any RandomAccessByteSource) throws {
        let tagLength = try ID3v2Tag.length(at: 0, in: source) ?? 0
        id3v2 = try ID3v2Tag(source: source)
        id3v1 = try ID3v1Tag(source: source)
        let end = try Self.audioEnd(source, hasID3v1: id3v1 != nil)
        let window = try [UInt8](source.read(at: tagLength, count: Self.searchLength))
        guard let first = Self.firstFrame(in: window) else { throw MPEGAudioError.noFrames }
        let header = first.header
        layer = header.layer ?? 3
        sampleRate = header.sampleRate
        channels = header.channels
        samplesPerFrame = header.samples
        let start = tagLength + UInt64(first.index)
        audioRange = start..<max(start, end)
        let audioBytes = Double(audioRange.count)
        let frameHead = Array(window[first.index...].prefix(256))
        if let vbr = EncoderHeader(frameHead, header: header) {
            encoder = vbr.encoder
            isVariableBitRate = vbr.isVariable
            // The length leaves out the encoder's delay and padding; the rate is over every frame.
            let coded = (vbr.frames ?? 0) * samplesPerFrame
            let samples = coded - vbr.delay - vbr.padding
            if samples > 0, sampleRate > 0 {
                duration = Double(samples) / Double(sampleRate)
                let bytes = vbr.bytes.map(Double.init) ?? audioBytes
                bitRate = vbr.isVariable || header.bitRate == nil
                    ? Int((bytes * 8 * Double(sampleRate) / Double(coded)).rounded())
                    : header.bitRate
            } else {
                bitRate = header.bitRate
                duration = Self.duration(bytes: audioBytes, bitRate: bitRate)
            }
            return
        }
        encoder = nil
        let sample = Self.frames(in: window, from: first.index, count: Self.sampledFrames)
        let rates = Set(sample.compactMap(\.bitRate))
        isVariableBitRate = rates.count > 1
        if isVariableBitRate, sampleRate > 0, !sample.isEmpty {
            let averageLength = Double(sample.map(\.length).reduce(0, +)) / Double(sample.count)
            let seconds = audioBytes / averageLength * Double(samplesPerFrame) / Double(sampleRate)
            duration = seconds
            bitRate = seconds > 0 ? Int((audioBytes * 8 / seconds).rounded()) : nil
        } else {
            bitRate = header.bitRate
            duration = Self.duration(bytes: audioBytes, bitRate: bitRate)
        }
    }

    private static func duration(bytes: Double, bitRate: Int?) -> Double? {
        guard let bitRate, bitRate > 0, bytes > 0 else { return nil }
        return bytes * 8 / Double(bitRate)
    }

    /// The tags: ID3v2's frames, then what ID3v1 adds to them.
    public func tags() throws -> MediaTags {
        var builder = MediaTagsBuilder()
        try id3v2?.add(to: &builder)
        id3v1?.add(to: &builder)
        return builder.build()
    }

    /// The encoder and its settings as the ID3v2 tag names them.
    public func encoderSettings() throws -> String? {
        try id3v2?.encoderSettings()
    }

    // MARK: - Finding the frames

    /// The first frame in `window` that two more follow, each where the one before it ends and each
    /// of the same layer and rate; or one that ends the window, for a stream shorter than three frames.
    private static func firstFrame(in window: [UInt8]) -> (index: Int, header: AudioFrameHeader)? {
        for index in window.indices where window[index] == 0xFF {
            guard let header = AudioFrameHeader.parse(window, at: index, syntax: .mpeg) else { continue }
            let run = frames(in: window, from: index, count: 3)
            let consistent = run.allSatisfy {
                $0.layer == header.layer && $0.sampleRate == header.sampleRate
            }
            let reachesEnd = run.last.map { _ in
                index + run.map(\.length).reduce(0, +) >= window.count
            } ?? false
            if consistent, run.count == 3 || reachesEnd { return (index, header) }
        }
        return nil
    }

    /// Up to `count` frames that follow one another from `index`.
    private static func frames(in window: [UInt8], from index: Int, count: Int) -> [AudioFrameHeader] {
        var found: [AudioFrameHeader] = []
        var cursor = index
        while found.count < count, let header = AudioFrameHeader.parse(
            window,
            at: cursor,
            syntax: .mpeg
        ) {
            found.append(header)
            cursor += header.length
        }
        return found
    }

    /// Where the sound ends: before an ID3v1 tag, and an APEv2 tag before that or at the very end. An
    /// APEv2 footer counts the tag's items and itself, and its flags say whether a header comes first.
    private static func audioEnd(_ source: any RandomAccessByteSource, hasID3v1: Bool) throws -> UInt64 {
        var end = source.length - (hasID3v1 ? ID3v1Tag.length : 0)
        guard end >= 32 else { return end }
        let footer = try source.read(at: end - 32, count: 32)
        guard footer.prefix(8) == Data("APETAGEX".utf8) else { return end }
        let size = UInt64(RIFFBytes.uint32(footer, at: 12))
        let hasHeader = RIFFBytes.uint32(footer, at: 20) & 0x8000_0000 != 0
        let total = size + (hasHeader ? 32 : 0)
        end = total <= end ? end - total : end
        return end
    }
}

/// The header an encoder writes in place of sound in a stream's first frame: `Xing` or `Info` after the
/// frame's side information, with LAME's own fields after it, or Fraunhofer's `VBRI` 32 bytes in.
private struct EncoderHeader {
    /// Frames after this one.
    var frames: Int?
    /// Bytes of sound, this frame included.
    var bytes: Int?
    var isVariable: Bool
    var encoder: String?
    /// Samples the encoder put before the sound and after it, which LAME counts and a gapless player
    /// leaves out, as FFmpeg does in timing the stream.
    var delay = 0
    var padding = 0

    init?(_ frame: [UInt8], header: AudioFrameHeader) {
        guard header.layer == 3 else { return nil }
        let isVersion1 = header.samples == 1152
        let sideInformation = header.channels == 1 ? (isVersion1 ? 17 : 9) : (isVersion1 ? 32 : 17)
        let xing = 4 + sideInformation
        let vbri = 4 + 32
        if frame.count >= xing + 8, Array(frame[xing..<xing + 4]) == Array("Xing".utf8)
            || Array(frame[xing..<xing + 4]) == Array("Info".utf8) {
            isVariable = frame[xing] == UInt8(ascii: "X")
            readXing(frame, at: xing)
        } else if frame.count >= vbri + 18, Array(frame[vbri..<vbri + 4]) == Array("VBRI".utf8) {
            bytes = Self.number(frame, at: vbri + 10)
            frames = Self.number(frame, at: vbri + 14)
            isVariable = true
        } else {
            return nil
        }
    }

    /// `Xing`'s flags say which of the frame count, the byte count, the table of contents and the
    /// quality follow, in that order; LAME's fields come after whichever do: nine bytes naming the
    /// encoder, then the method in the low half of the next. LAME's methods 1 and 8 are a constant
    /// rate; ABR's 2 and 9 vary, as VBR's do. 21 bytes in, twelve bits each, are the delay and the
    /// padding, which FFmpeg reads when the encoder is LAME's or its own.
    private mutating func readXing(_ frame: [UInt8], at start: Int) {
        let flags = Self.number(frame, at: start + 4) ?? 0
        var cursor = start + 8
        if flags & 1 != 0 {
            frames = Self.number(frame, at: cursor)
            cursor += 4
        }
        if flags & 2 != 0 {
            bytes = Self.number(frame, at: cursor)
            cursor += 4
        }
        if flags & 4 != 0 { cursor += 100 }
        if flags & 8 != 0 { cursor += 4 }
        guard cursor + 10 <= frame.count else { return }
        let field = frame[cursor..<cursor + 9].prefix { $0 != 0 }
        guard !field.isEmpty, field.allSatisfy({ (0x20...0x7E).contains($0) }) else { return }
        let name = (String(bytes: field, encoding: .ascii) ?? "").trimmingCharacters(
            in: .whitespaces
        )
        guard !name.isEmpty else { return }
        encoder = name
        guard ["LAME", "Lavf", "Lavc"].contains(where: name.hasPrefix), cursor + 24 <= frame.count else { return }
        let method = frame[cursor + 9] & 0x0F
        if [1, 8].contains(method) { isVariable = false }
        if [2, 3, 4, 5, 6, 9].contains(method) { isVariable = true }
        let gap = Int(frame[cursor + 21]) << 16 | Int(frame[cursor + 22]) << 8 | Int(
            frame[cursor + 23]
        )
        delay = gap >> 12
        padding = gap & 0xFFF
    }

    private static func number(_ frame: [UInt8], at index: Int) -> Int? {
        guard index + 4 <= frame.count else { return nil }
        return Int(MP4Bytes.uint32(Data(frame[index..<index + 4]), at: 0))
    }
}
