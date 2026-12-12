import CoreMedia
import CoreVideo
import DirnexCore
import Foundation
import Testing

@testable import Dirnex

/// Interlaced video in the core's player (PLAN.md §M42 ▸ Deinterlacing): each interlaced picture shown
/// as its two fields, one after the other at half the picture's length each, every field made whole on
/// the GPU from its own rows and the pictures either side.
///
/// The MPEG-2 fixtures give each field a grey of its own, which no single picture can show both of: a
/// woven picture shows stripes, a field shown at the wrong moment the other grey.
@Suite("Deinterlacing")
struct PictureDeinterlacerTests {
    /// Each picture's two greys, a step apart from the last, so that a field shown out of place shows.
    private static let fields = (0..<5).map { (top: 40 + 20 * $0, bottom: 200 - 20 * $0) }

    @Test("an interlaced MPEG-2 picture is shown top field then bottom, each whole and for 20 ms")
    func topFieldFirst() throws {
        let samples = try Self.play(topFieldFirst: true)
        try #require(samples.count == 2 * Self.fields.count, "two pictures to every one")
        for (index, sample) in samples.enumerated() {
            let picture = Self.fields[index / 2]
            Self.expectWhole(sample, grey: index.isMultiple(of: 2) ? picture.top : picture.bottom)
            #expect(
                CMSampleBufferGetPresentationTimeStamp(sample).value == Int64(index) * 20_000_000
            )
            #expect(CMSampleBufferGetDuration(sample).value == 20_000_000)
        }
    }

    @Test("one stated bottom field first is shown bottom field then top")
    func bottomFieldFirst() throws {
        let samples = try Self.play(topFieldFirst: false)
        try #require(samples.count == 2 * Self.fields.count)
        for (index, sample) in samples.enumerated() {
            let picture = Self.fields[index / 2]
            Self.expectWhole(sample, grey: index.isMultiple(of: 2) ? picture.bottom : picture.top)
        }
    }

    /// The core decodes interlaced MPEG-4 Part 2, which VideoToolbox refuses, and each plane states its
    /// order, which neither container does here (PLAN.md §M43 ▸ Slice 5).
    @Test(
        "an interlaced MPEG-4 picture is shown as its two fields, in the order its plane states",
        arguments: QuickViewMPEG4Tests.Container.allCases,
        [MPEG4Fixtures.Clip.greysTopFirst, .greysBottomFirst]
    )
    func mpeg4Fields(container: QuickViewMPEG4Tests.Container, clip: MPEG4Fixtures.Clip) throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("interlaced.\(container.rawValue)")
        try container.write(to: url, clip)
        let preparation = try #require(try container.prepare(url))
        let video = try #require(preparation.video)
        try #require(video.fields != nil, "an interlaced layer may hold fields")
        #expect(try #require(SampleBufferPictureStream(video)).decodesInCore)
        let samples = try QuickViewMPEG2Tests.samples(video, from: preparation.demuxer)
        try #require(samples.count == 2 * clip.count, "two pictures to every one")
        for (index, sample) in samples.enumerated() {
            let picture = index / 2
            Self.expectWhole(
                sample,
                grey: index.isMultiple(of: 2) ? 40 + 16 * picture : 200 - 16 * picture
            )
            #expect(
                CMSampleBufferGetPresentationTimeStamp(sample).value == Int64(index) * 20_000_000
            )
            #expect(CMSampleBufferGetDuration(sample).value == 20_000_000)
        }
    }

    @Test("a still picture's other field comes back as it was, in a two-plane picture")
    func stillPicture() throws {
        let deinterlacer = try #require(PictureDeinterlacer())
        // Two rows of one grey, two of another, down the whole picture, in luma and chroma alike: a
        // guess from the kept field's rows alone would make every left-out row their average.
        let picture = try Self.picture(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) { plane, row in
            (row / 2).isMultiple(of: 2) ? (plane == 0 ? 50 : 100) : (plane == 0 ? 200 : 150)
        }
        for (isTop, isSecond) in [(true, false), (false, true), (false, false), (true, true)] {
            let field = try #require(deinterlacer.field(
                of: picture,
                previous: picture,
                next: picture,
                isTop: isTop,
                isSecond: isSecond
            ))
            #expect(
                CVPixelBufferGetPixelFormatType(field) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            )
            #expect(Self.bytes(field) == Self.bytes(picture), "top \(isTop), second \(isSecond)")
        }
    }

    @Test("where the picture moves, the left-out rows follow the kept field")
    func movingPicture() throws {
        let deinterlacer = try #require(PictureDeinterlacer())
        let format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        // Light comes on between the fields: dark before, the top field lit and the bottom not yet,
        // lit after.
        let before = try Self.picture(format) { plane, _ in plane == 1 ? 128 : 30 }
        let woven = try Self.picture(format) { plane, row in
            plane == 1 ? 128 : row.isMultiple(of: 2) ? 100 : 30
        }
        let after = try Self.picture(format) { plane, _ in plane == 1 ? 128 : 100 }
        let top = try #require(deinterlacer.field(
            of: woven,
            previous: before,
            next: after,
            isTop: true,
            isSecond: false
        ))
        let bottom = try #require(deinterlacer.field(
            of: woven,
            previous: before,
            next: after,
            isTop: false,
            isSecond: true
        ))
        #expect(Set(Self.bytes(top)[0]) == [100])
        #expect(Set(Self.bytes(bottom)[0]) == [30])
    }

    @Test("a picture in a format the kernel does not read is left to be shown whole")
    func otherFormats() throws {
        let deinterlacer = try #require(PictureDeinterlacer())
        let picture = try Self.picture(kCVPixelFormatType_32BGRA) { _, _ in 0 }
        #expect(deinterlacer.field(
            of: picture,
            previous: picture,
            next: picture,
            isTop: true,
            isSecond: false
        ) == nil)
    }

    // MARK: - Helpers

    /// The fixture's pictures as the feed hands them to the display layer.
    private static func play(topFieldFirst: Bool) throws -> [CMSampleBuffer] {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("interlaced.mkv")
        try MPEG2Fixtures.writeInterlacedMovie(to: url, fields: fields, topFieldFirst: topFieldFirst)
        let file = try MatroskaFile(source: FileByteSource(url: url))
        let preparation = try #require(SampleBufferPreparation.prepare(file, language: nil))
        let video = try #require(preparation.video)
        try #require(video.fields != nil, "a sequence not stated progressive may hold fields")
        return try QuickViewMPEG2Tests.samples(video, from: preparation.demuxer)
    }

    /// Expects every luma sample of `sample`'s picture to be `grey`, two rows in from the top and the
    /// bottom: those rows have only one row of the kept field on their far side, and yadif lets the
    /// other field through there.
    private static func expectWhole(
        _ sample: CMSampleBuffer,
        grey: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let image = CMSampleBufferGetImageBuffer(sample) else {
            Issue.record("no picture", sourceLocation: sourceLocation)
            return
        }
        let rows = bytes(image)[0]
        let width = CVPixelBufferGetWidth(image)
        let lumas = (2..<CVPixelBufferGetHeight(image) - 2).flatMap { row in
            (0..<width).map { Int(rows[(row * width) + $0]) }
        }
        #expect(Set(lumas) == [grey], sourceLocation: sourceLocation)
    }

    /// A 720 × 576 picture on an IOSurface, as VideoToolbox makes them for the deinterlacer, each byte
    /// of `plane` row `row` set to `value(plane, row)`.
    private static func picture(
        _ format: OSType,
        value: (_ plane: Int, _ row: Int) -> UInt8
    ) throws -> CVPixelBuffer {
        var picture: CVPixelBuffer?
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        CVPixelBufferCreate(nil, 720, 576, format, attributes as CFDictionary, &picture)
        let made = try #require(picture)
        CVPixelBufferLockBaseAddress(made, [])
        defer { CVPixelBufferUnlockBaseAddress(made, []) }
        for plane in 0..<max(1, CVPixelBufferGetPlaneCount(made)) {
            let layout = Layout(made, plane: plane)
            for row in 0..<layout.height {
                (layout.base + row * layout.rowBytes).initialize(
                    repeating: value(plane, row),
                    count: layout.rowBytes
                )
            }
        }
        return made
    }

    /// Each plane's bytes, row after row, the padding at each row's end left out; a packed picture's
    /// luma bytes alone.
    private static func bytes(_ image: CVPixelBuffer) -> [[UInt8]] {
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard CVPixelBufferIsPlanar(image) else {
            let layout = Layout(image, plane: 0)
            return [(0..<layout.height).flatMap { row in
                (0..<CVPixelBufferGetWidth(image)).map { layout.base[
                    row * layout.rowBytes + 2 * $0 + 1
                ] }
            }]
        }
        return (0..<CVPixelBufferGetPlaneCount(image)).map { plane in
            let layout = Layout(image, plane: plane)
            let width = CVPixelBufferGetWidthOfPlane(image, plane) * (plane == 0 ? 1 : 2)
            return (0..<layout.height).flatMap { row in
                (0..<width).map { layout.base[row * layout.rowBytes + $0] }
            }
        }
    }

    /// Where one plane's bytes start, how far apart its rows are, and how many there are, read from a
    /// locked picture.
    private struct Layout {
        let base: UnsafeMutablePointer<UInt8>
        let rowBytes: Int
        let height: Int

        init(_ image: CVPixelBuffer, plane: Int) {
            let planar = CVPixelBufferIsPlanar(image)
            let address = planar
                ? CVPixelBufferGetBaseAddressOfPlane(image, plane)
                : CVPixelBufferGetBaseAddress(image)
            base = address!.assumingMemoryBound(to: UInt8.self)
            rowBytes = planar
                ? CVPixelBufferGetBytesPerRowOfPlane(image, plane)
                : CVPixelBufferGetBytesPerRow(image)
            height = planar ? CVPixelBufferGetHeightOfPlane(image, plane) : CVPixelBufferGetHeight(
                image
            )
        }
    }
}
