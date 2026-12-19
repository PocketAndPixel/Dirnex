import Foundation

/// Reading a film back once an edit of its metadata is written (PLAN.md §M46 ▸ Slice 7).
extension MP4FilmEdit {
    /// Whether `source`, the file once written, reads as `original` with the plan's metadata: the same
    /// length and tracks, every track's samples where they were, the tags as edited and the rest as they
    /// were, and the new `moov` where the plan put it, the only one.
    static func readsAsPlanned(
        _ source: any RandomAccessByteSource,
        plan: MP4FilmPlan,
        original: MP4File
    ) -> Bool {
        guard let reread = try? MP4File(source: source),
              MP4FilmMetadata(reread).normalized == plan.expected,
              reread.duration == original.duration, reread.creationDate == original.creationDate,
              reread.encoder == original.encoder,
              reread.tracks.map(TrackLook.init) == original.tracks.map(TrackLook.init)
        else { return false }
        var tags = SoundMetadata(original.tags)
        tags.title = plan.expected.title
        guard SoundTagEditing.readsAsEdited(
                  reread.tags,
                  expected: tags,
                  original: original.tags,
                  vanishing: plan.vanishing,
                  pictures: SoundPictureSlot.unchanged(original.tags.pictures.count)
              ),
              let top = try? MP4MetadataWrite.topLevel(source),
              top.count(where: { $0.type == "moov" }) == 1,
              let movie = top.first(where: { $0.type == "moov" }), movie.start == plan.moovOffset
        else { return false }
        return (try? source.read(at: movie.start, count: Int(movie.end - movie.start))) == plan.moov
    }

    /// What a track is, where an edit leaves it alone.
    private struct TrackLook: Equatable {
        let id: UInt32
        let kind: MP4Track.Kind
        let format: String
        let alternateGroup: UInt16
        let isForced: Bool
        let channels: Int?
        let shape: MP4TrackShape
        let samples: Int

        init(_ track: MP4Track) {
            id = track.id
            kind = track.kind
            format = track.format
            alternateGroup = track.alternateGroup
            isForced = track.isForced
            channels = track.channels
            shape = track.shape
            samples = track.samples.samples.count
        }
    }
}
