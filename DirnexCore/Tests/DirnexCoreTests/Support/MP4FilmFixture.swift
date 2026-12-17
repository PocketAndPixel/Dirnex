import Foundation
import Testing

@testable import DirnexCore

/// The films an edit of their metadata is planned for (PLAN.md §M46 ▸ Slice 7), and the file a plan would
/// leave, made in memory and read back by the core's own reader.
enum MP4FilmFixture {
    typealias Box = SoundEditFixture.MP4Box

    static func bytes(_ name: String) throws -> Data {
        try Data(contentsOf: MP4FileTests.url(name))
    }

    static func file(_ data: Data) throws -> MP4File {
        try MP4File(source: DataByteSource(data))
    }

    /// What Get Info shows of the film in `data`, as an edit starts from it.
    static func metadata(_ data: Data) throws -> MP4FilmMetadata {
        try MP4FilmMetadata(file(data))
    }

    static func plan(_ edited: MP4FilmMetadata, _ data: Data) throws -> MP4FilmPlan? {
        try MP4FilmEdit.plan(edited, file: file(data), source: DataByteSource(data))
    }

    /// The file once `edit` is written into `data`.
    static func applied(_ edit: FileSpliceEdit, to data: Data) -> Data {
        var bytes = [UInt8](data)
        for patch in edit.patches {
            let at = Int(patch.offset)
            bytes.replaceSubrange(at..<at + patch.replacement.count, with: patch.replacement)
        }
        let at = Int(edit.offset)
        bytes.replaceSubrange(at..<at + edit.old.count, with: edit.new)
        return Data(bytes)
    }

    /// The file `edited` leaves of `data`, checked as a save checks it, both as written and as read
    /// through `EditedByteSource`, which have to agree byte for byte.
    static func saved(
        _ edited: MP4FilmMetadata,
        _ data: Data,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws -> (data: Data, plan: MP4FilmPlan) {
        let plan = try #require(try plan(edited, data), sourceLocation: sourceLocation)
        let new = applied(plan.edit, to: data)
        let source = DataByteSource(new)
        let view = EditedByteSource(base: DataByteSource(data), edit: plan.edit)
        #expect(try view.read(at: 0, count: new.count + 10) == new, sourceLocation: sourceLocation)
        #expect(FileSpliceWrite.holds(plan.edit, source: source), sourceLocation: sourceLocation)
        #expect(
            FileSpliceWrite.holds(plan.edit.inverse, source: DataByteSource(data)),
            "the plan's originals are the file's",
            sourceLocation: sourceLocation
        )
        #expect(
            MP4FilmEdit.readsAsPlanned(source, plan: plan, original: try file(data)),
            sourceLocation: sourceLocation
        )
        #expect(
            applied(plan.edit.inverse, to: new) == data,
            "the inverse puts it back",
            sourceLocation: sourceLocation
        )
        #expect(
            try SoundEditFixture.sound(new) == SoundEditFixture.sound(data),
            "the samples untouched",
            sourceLocation: sourceLocation
        )
        return (new, plan)
    }

    // MARK: - Editing

    /// `data`'s metadata with `change` made to the track `id`.
    static func edited(
        _ data: Data,
        track id: UInt32,
        _ change: (inout MP4FilmMetadata.Track) -> Void
    ) throws -> MP4FilmMetadata {
        var metadata = try metadata(data)
        let index = try #require(metadata.tracks.firstIndex { $0.id == id })
        change(&metadata.tracks[index])
        return metadata
    }

    static func retitled(_ data: Data, _ title: String?) throws -> MP4FilmMetadata {
        var metadata = try metadata(data)
        metadata.title = title
        return metadata
    }

    // MARK: - Boxes

    /// The body of the box at `path` in the `trak` numbered `id`, `mdia/hdlr` for one, or `nil` where the
    /// track has none.
    static func trackBox(_ path: [String], track id: UInt32, in data: Data) throws -> Data? {
        let movie = try SoundEditFixture.box(["moov"], in: data)
        for trak in SoundEditFixture.boxes(data, movie.start + 8..<movie.end) where trak.type == "trak" {
            let header = try #require(SoundEditFixture.boxes(data, trak.start + 8..<trak.end).first {
                $0.type == "tkhd"
            })
            let number = data[header.start + 20..<header.start + 24].reduce(0) { $0 << 8 | Int($1) }
            guard number == id else { continue }
            var range = trak.start + 8..<trak.end
            var found: Box?
            for type in path {
                let box = SoundEditFixture.boxes(data, range).first { $0.type == type }
                guard let box else { return nil }
                found = box
                range = box.start + 8..<box.end
            }
            return found.map { data[$0.start + 8..<$0.end] }
        }
        throw MP4FilmEditRefusal.tracksDiffer
    }

    /// The packed language of `mdhd` in the track numbered `id`.
    static func packedLanguage(track id: UInt32, in data: Data) throws -> Int {
        let header = try #require(try trackBox(["mdia", "mdhd"], track: id, in: data))
        return header[header.startIndex + 20..<header.startIndex + 22].reduce(0) { $0 << 8 | Int($1) }
    }

    /// The top-level boxes' types, in order.
    static func layout(_ data: Data) -> [String] {
        SoundEditFixture.boxes(data, 0..<data.count).map(\.type)
    }

    /// `data` with `new` added at the end of `moov`.
    static func appendingToMovie(_ new: [UInt8], _ data: Data) throws -> Data {
        let movie = try SoundEditFixture.box(["moov"], in: data)
        return SoundEditFixture.inserting(new, into: data, at: movie.end, growing: [movie])
    }

    /// QuickTime's keyed `meta`: no version, its handler `mdta`, a `keys` box naming `items`' keys in
    /// order, and an item for each holding its text.
    static func keyedMeta(_ items: [(key: String, value: String)]) -> [UInt8] {
        typealias Writer = MP4TestWriter
        let handler = Writer.box(
            "hdlr",
            Writer.be32(0),
            Writer.be32(0),
            Array("mdta".utf8),
            [UInt8](repeating: 0, count: 13)
        )
        let keys = Writer.box(
            "keys",
            Writer.be32(0),
            Writer.be32(items.count),
            items.flatMap { Writer.box("mdta", Array($0.key.utf8)) }
        )
        let list = items.enumerated().flatMap { index, item in
            Writer.be32(24 + item.value.utf8.count) + Writer.be32(index + 1)
                + Writer.box("data", Writer.be32(1), Writer.be32(0), Array(item.value.utf8))
        }
        return Writer.box("meta", handler, keys, Writer.box("ilst", list))
    }
}
