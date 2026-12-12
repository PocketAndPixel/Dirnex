import CoreMedia
import DirnexCore

/// A picture track from its packets to the sample buffers the display layer shows (PLAN.md §M42 ▸
/// Playback over a share and ▸ Deinterlacing): each packet decoded here (``SampleBufferPictures``), the
/// pictures put back in the order they are shown, and an interlaced picture shown as its two fields, one
/// after the other, each made whole on the GPU (``PictureDeinterlacer``).
///
/// Used on the feed's queue alone.
final class SampleBufferPictureStream {
    /// A decoded picture, and how it is shown, which is read from its packet as the packets are
    /// decoded, in the order the file stores them.
    private struct Decoded {
        let image: CVImageBuffer
        let scan: PictureScan
    }

    private let pictures: SampleBufferPictures
    private var order = DecodedPictureOrder<Decoded>()
    private var schedule = PictureFieldSchedule<CVImageBuffer>()
    /// Reads which pictures are interlaced; `nil` for a track none of whose pictures can be, or on a
    /// Mac where the deinterlacer cannot run, where every picture is shown whole.
    private var fields: PictureFieldReader?
    private let deinterlacer: PictureDeinterlacer?

    /// `nil` when neither VideoToolbox nor the core decodes the track; the display layer then decodes
    /// its packets itself.
    init?(_ track: SampleBufferPreparation.Track) {
        let deinterlacer = track.fields == nil ? nil : PictureDeinterlacer()
        guard let pictures = SampleBufferPictures(
            description: track.description,
            video: track.video,
            forMetal: deinterlacer != nil
        ) else { return nil }
        self.pictures = pictures
        self.deinterlacer = deinterlacer
        fields = deinterlacer == nil ? nil : track.fields
    }

    /// The next picture to show, reading the track's packets with `read` as they are needed, which
    /// answers `nil` once the track has run out; `nil` once every picture has been shown.
    func next(reading read: () -> MediaPacket?) -> CMSampleBuffer? {
        while true {
            if let shown = schedule.next() {
                if let sample = sampleBuffer(shown) { return sample }
            } else if let decoded = order.nextToShow() {
                schedule.add(
                    decoded.picture.image,
                    scan: decoded.picture.scan,
                    time: decoded.time,
                    duration: decoded.duration
                )
            } else if order.wantsPacket {
                if let packet = read() {
                    order.add(packet)
                } else {
                    order.endOfTrack()
                }
            } else if let next = order.nextToDecode() {
                let scan = fields?.scan(next.packet.data) ?? .progressive
                order.decoded(
                    next.number,
                    picture: pictures.decode(next.packet).map { Decoded(image: $0, scan: scan) }
                )
            } else if !schedule.isFinished {
                schedule.endOfTrack()
            } else {
                return nil
            }
        }
    }

    /// Drop every picture waiting, and whatever the decoder keeps, for a seek.
    func reset() {
        order.reset()
        schedule.reset()
        pictures.reset()
    }

    /// Whether the core decodes the pictures (PLAN.md §M43 ▸ Slice 4).
    var decodesInCore: Bool {
        pictures.decodesInCore
    }

    /// `shown`, a field of it made whole where it is one; a field the deinterlacer cannot read is shown
    /// as the whole picture, as before.
    private func sampleBuffer(_ shown: PictureFieldSchedule<CVImageBuffer>.Shown) -> CMSampleBuffer? {
        let image = shown.field.flatMap { field in
            deinterlacer?.field(
                of: shown.picture,
                previous: field.previous,
                next: field.next,
                isTop: field.isTop,
                isSecond: field.isSecond
            )
        } ?? shown.picture
        return pictures.sampleBuffer(image, time: shown.time, duration: shown.duration)
    }
}
