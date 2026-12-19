import Foundation

/// Writing an MP3's tags (PLAN.md §M46 ▸ Slice 6): the ID3v2 tag at its head, and the ID3v1 tag at its end
/// where it has one.
///
/// **The ID3v2 tag is written in its own length where its padding takes the edit**, 1.1 KB at the median
/// of the 45 tags on the development Mac and its share (probed 2026-12-17). Otherwise it is written with
/// 4 KiB of padding and the frames after it move: the whole file is written again, which for an MP3 is a
/// few megabytes. So is a file with no ID3v2 tag, 28 of the 73 there, which gets one.
///
/// **ID3v1 follows ID3v2** (`ID3v1Tag.edited`), and 59 of those files have one, 18 of them alone.
///
/// **A cover goes into the ID3v2 tag** (`ID3v2TagEdit.coverPlace`, PLAN.md §M46 ▸ Slice 10): ID3v1 has no
/// place for one.
enum MPEGAudioMetadataWrite {
    /// The plan for giving `file`, read from `source` with the tags `original`, the tags `edited`, the
    /// cover `cover` and the other tags `other`, or `nil` where they are its own.
    static func plan(
        _ edited: SoundMetadata,
        cover: SoundCoverEdit? = nil,
        other: SoundOtherTags? = nil,
        file: MPEGAudioFile,
        tags original: MediaTags,
        source: any RandomAccessByteSource
    ) throws -> SoundTagPlan? {
        let changes = edited.changes(from: SoundMetadata(original))
        let pictures = try SoundPictureChange(cover, pictures: original.pictures, source: source)
        guard !changes.isEmpty || pictures != nil || other?.hasChanges == true else { return nil }
        try SoundTagLimits.check(edited)
        var replacements: [SoundFileEdit.Replacement] = []
        let others: SoundOtherTagsOutcome
        let stored = try ID3v2TagEdit(source: source)
        let isNew = stored == nil
        if let stored {
            guard let tag = try ID3v2Tag(source: source) else { throw SoundEditRefusal.unusualTag }
            let frames: Data
            (frames, others) = try stored.editedFrames(
                edited,
                changes: changes,
                other: other,
                original: original,
                tag: tag,
                cover: pictures.map { try stored.coverPlace($0, pictures: original.pictures) }
            )
            let rewritten = ID3v2TagEdit.tag(
                version: stored.version,
                flags: stored.flags,
                frames: frames,
                length: stored.length
            )
            replacements.append(.init(offset: 0, original: stored.stored, replacement: rewritten))
        } else {
            // Every field, not only the changed ones: FFmpeg reads ID3v1 only where a file has no ID3v2 tag,
            // so a tag of the edit alone would hide what ID3v1 holds (seen on the share's copies,
            // 2026-12-17).
            var frames = Data()
            for field in SoundMetadata.Field.allCases {
                frames += try ID3v2TagEdit.frames(
                    for: field,
                    edited: edited.normalized,
                    replacing: [],
                    version: 3
                )
            }
            let added = try SoundOtherTagsPlan(other, entries: [], replaced: [], original: original)
            for tag in added.added { frames += ID3v2TagEdit.frame(for: tag, version: 3) }
            others = SoundOtherTagsOutcome(added, vanishing: [])
            if let cover = pictures?.added { frames += ID3v2TagEdit.pictureFrame(cover, version: 3) }
            if !frames.isEmpty {
                let tag = ID3v2TagEdit.tag(version: 3, flags: 0, frames: frames, length: nil)
                replacements.append(.init(offset: 0, original: Data(), replacement: tag))
            }
        }
        if file.id3v1 != nil {
            let offset = source.length - ID3v1Tag.length
            let bytes = try source.read(at: offset, count: Int(ID3v1Tag.length))
            replacements.append(.init(
                offset: offset,
                original: bytes,
                replacement: ID3v1Tag.edited(bytes, edited: edited, changes: changes)
            ))
        }
        let written = isNew ? Set(SoundMetadata.Field.allCases) : changes
        return SoundTagPlan(
            edit: SoundFileEdit(replacements, fileLength: source.length),
            expected: expected(edited, written: written),
            other: others.expected,
            vanishing: others.vanishing,
            pictures: pictures?.slots(count: original.pictures.count)
                ?? SoundPictureSlot.unchanged(original.pictures.count)
        )
    }

    /// The edit as ID3 reads it back: a genre that is a number, or a reference such as "(17)", reads as
    /// the genre the table names, where the genre is `written`.
    private static func expected(_ edited: SoundMetadata, written: Set<SoundMetadata.Field>) -> SoundMetadata {
        var expected = edited.normalized
        if written.contains(.genre), let genre = expected.genre {
            var seen: Set<String> = []
            expected.genre = ID3v2Tag.genres(genre).filter { seen.insert($0).inserted }
                .joined(separator: MediaTags.valueSeparator)
        }
        return expected
    }

    // MARK: - Reading back

    /// Whether `reread`, the file once written, reads as `original` with the plan's tags: the same stream,
    /// its frames where the plan moved them, and the tags as edited. `tags` and `encoderSettings` are what
    /// `original` held, read before the write, since its tags are read from the file it now names.
    static func readsAsPlanned(
        _ reread: MPEGAudioFile,
        original: MPEGAudioFile,
        tags: MediaTags,
        encoderSettings: String?,
        plan: SoundTagPlan
    ) throws -> Bool {
        guard reread.layer == original.layer, reread.sampleRate == original.sampleRate,
              reread.channels == original.channels, reread.samplesPerFrame == original.samplesPerFrame,
              reread.duration == original.duration, reread.bitRate == original.bitRate,
              reread.isVariableBitRate == original.isVariableBitRate, reread.encoder == original.encoder,
              reread.audioRange.count == original.audioRange.count,
              reread.audioRange.lowerBound == plan.edit.newOffset(of: original.audioRange.lowerBound),
              try reread.encoderSettings() == encoderSettings
        else { return false }
        return try SoundTagEditing.readsAsEdited(
            reread.tags(),
            expected: plan.expected,
            original: tags,
            other: plan.other,
            vanishing: plan.vanishing,
            pictures: plan.pictures
        )
    }
}
