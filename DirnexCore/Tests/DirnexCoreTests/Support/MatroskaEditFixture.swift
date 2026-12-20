import Foundation

@testable import DirnexCore

/// A Matroska file in the shape mkvmerge writes, built for the edit tests (PLAN.md §M46 ▸ Slice 4):
/// `SeekHead`, `Void`, `Info`, `Tracks`, `Void`, `Chapters`, `Void`, the clusters, then `Cues` and
/// `Tags` at the end, with the room in each `Void` chosen by the test. Its three tracks spell their
/// languages the three ways the probe met: `LanguageBCP47` alone (mkvmerge 51 and later for English),
/// both elements, and `Language` alone (older muxers). The title and names are made up.
struct MatroskaEditFixture {
    /// Bytes of room after the `SeekHead`, after `Tracks` and after `Chapters`, each a whole `Void`;
    /// 0 for none.
    var voidAfterSeekHead = 40
    var voidAfterTracks = 60
    var voidAfterChapters = 20
    var title: String? = "A Made-Up Film"
    var clusterCount = 3
    /// A second `SeekHead` at the end of the file naming the cues, as mkvmerge 3.4 wrote one.
    var secondSeekHead = false
    /// A `Position` in each cluster, as no muxer probed writes.
    var clusterPositions = false
    /// Where among `Tracks`' children a `CRC-32` goes, holding the sum of the children after it, as
    /// FFmpeg writes one first; `nil` for none.
    var tracksChecksum: Int?
    var extraTrackEntryChildren: [[UInt8]] = []

    static let tagsID: UInt32 = 0x1254C367
    static let chaptersID: UInt32 = 0x1043A770

    var tracks: [UInt8] {
        var children: [[UInt8]] = [
            MKV.track(1, type: 1, codec: "V_MPEG4/ISO/AVC", [
                EBMLWriter.string(0x22B59D, "en"),
                MKV.video(width: 640, height: 360)
            ] + extraTrackEntryChildren),
            MKV.track(2, type: 2, codec: "A_AC3", [
                EBMLWriter.string(0x536E, "Made-up dub"),
                EBMLWriter.string(0x22B59C, "rus"),
                EBMLWriter.string(0x22B59D, "ru"),
                EBMLWriter.uint(0x88, 0)
            ]),
            MKV.track(3, type: 0x11, codec: "S_TEXT/UTF8", [
                EBMLWriter.string(0x22B59C, "ger"),
                EBMLWriter.uint(0x55AA, 1)
            ])
        ]
        if let index = tracksChecksum {
            let sum = CRC32.checksum(of: Data(children[index...].joined()))
            children.insert(
                EBMLWriter.element(
                    0xBF,
                    (0..<4).map { UInt8(truncatingIfNeeded: sum >> (8 * UInt32($0))) }
                ),
                at: index
            )
        }
        return EBMLWriter.parent(0x1654AE6B, children)
    }

    func cluster(_ index: Int, position: UInt64) -> [UInt8] {
        var children: [[UInt8]] = []
        if clusterPositions { children.append(EBMLWriter.uint(0xA7, position, width: 8)) }
        children += [
            MKV.simpleBlock(
                track: 1,
                time: 0,
                frames: [[UInt8](repeating: UInt8(0x10 + index), count: 300)]
            ),
            MKV.simpleBlock(
                track: 2,
                time: 0,
                frames: [[0x0B, 0x77, UInt8(index)] + [UInt8](repeating: 0x55, count: 60)]
            )
        ]
        return MKV.cluster(time: UInt64(index) * 1000, children)
    }

    var tags: [UInt8] {
        EBMLWriter.parent(Self.tagsID, [1, 2].map { track in
            EBMLWriter.parent(0x7373, [
                EBMLWriter.parent(0x63C0, [EBMLWriter.uint(0x63C5, track * 1000)]),
                EBMLWriter.parent(0x67C8, [
                    EBMLWriter.string(0x45A3, "BPS"),
                    EBMLWriter.string(0x4487, "\(track * 64_000)")
                ])
            ])
        })
    }

    var chapters: [UInt8] {
        EBMLWriter.parent(Self.chaptersID, [
            EBMLWriter.parent(
                0x45B9,
                [EBMLWriter.parent(0xB6, [EBMLWriter.uint(0x73C4, 7), EBMLWriter.uint(0x91, 0)])]
            )
        ])
    }

    /// The segment's children, with every position worked out: a `SeekHead` and the cues write theirs
    /// eight bytes wide, so the lengths do not depend on them and one pass of positions settles it.
    var children: [[UInt8]] {
        func layout(_ positions: [UInt64]) -> [[UInt8]] {
            func at(_ index: Int) -> UInt64 { positions.isEmpty ? 0 : positions[index] }
            var head: [[UInt8]] = []
            var clusterIndices: [Int] = []
            var named: [(UInt32, Int)] = []
            head.append([]) // the SeekHead, filled below
            if voidAfterSeekHead > 0 { head.append(
                EBMLEncoding.void(length: voidAfterSeekHead) ?? []
            ) }
            named.append((MatroskaHeadEdit.infoID, head.count))
            head.append(MKV.info(duration: 3000, title: title))
            named.append((MatroskaHeadEdit.tracksID, head.count))
            head.append(tracks)
            if voidAfterTracks > 0 { head.append(EBMLEncoding.void(length: voidAfterTracks) ?? []) }
            named.append((Self.chaptersID, head.count))
            head.append(chapters)
            if voidAfterChapters > 0 { head.append(
                EBMLEncoding.void(length: voidAfterChapters) ?? []
            ) }
            for index in 0..<clusterCount {
                clusterIndices.append(head.count)
                head.append(cluster(index, position: at(head.count)))
            }
            named.append((MatroskaHead.cues, head.count))
            head.append(MKV.cues(clusterIndices.enumerated().map { index, child in
                (UInt64(index) * 1000, [(UInt64(1), at(child))])
            }))
            named.append((Self.tagsID, head.count))
            head.append(tags)
            if secondSeekHead {
                named.append((MatroskaHeadLayout.seekHeadID, head.count))
                head.append(MKV.seekHead([(MatroskaHead.cues, at(head.count - 2))]))
            }
            head[0] = MKV.seekHead(named.map { ($0.0, at($0.1)) })
            return head
        }
        return layout(MKV.positions(layout([])))
    }

    var data: Data {
        Data(MKV.header() + MKV.segment(children, size: .eight))
    }

    func file() throws -> MatroskaFile {
        try MatroskaFile(source: DataByteSource(data))
    }
}

/// A source with patches laid over another, as the file would read once they were written: the way the
/// tests read an edit back from a capture of a real file too large to hold.
struct PatchedByteSource: RandomAccessByteSource {
    let base: any RandomAccessByteSource
    let patches: [FilePatch]

    var length: UInt64 { base.length }

    func read(at offset: UInt64, count: Int) throws -> Data {
        var data = try base.read(at: offset, count: count)
        let end = offset + UInt64(data.count)
        for patch in patches {
            let patchEnd = patch.offset + UInt64(patch.replacement.count)
            let from = max(offset, patch.offset)
            let upTo = min(end, patchEnd)
            guard from < upTo else { continue }
            let source = patch.replacement.startIndex + Int(from - patch.offset)
            data.replaceSubrange(
                data.startIndex + Int(from - offset)..<data.startIndex + Int(upTo - offset),
                with: patch.replacement[source..<source + Int(upTo - from)]
            )
        }
        return data
    }
}

extension Data {
    /// The bytes with `patches` written over them.
    func patched(_ patches: [FilePatch]) -> Data {
        var data = self
        for patch in patches {
            let start = data.startIndex + Int(patch.offset)
            data.replaceSubrange(start..<start + patch.replacement.count, with: patch.replacement)
        }
        return data
    }
}
