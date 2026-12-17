import Foundation
import Testing

@testable import DirnexCore

/// Photos and songs written to disk for a batch (PLAN.md §M46 ▸ Slice 8), and a reader standing in for
/// ImageIO that reads what the batch changes, the date taken and the place, out of the photo's EXIF as the
/// core wrote it, and gives every other detail as the base has it.
enum MetadataBatchFixture {
    private typealias Writer = PhotoTestWriter

    /// A JPEG taken at `taken` ("2020:01:02 03:04:05") with the camera block's place, or with no date and no
    /// place for `nil`.
    static func photo(in tree: TempTree, name: String, taken: String?) throws -> String {
        var tiff = Writer.cameraTIFF()
        if let taken {
            tiff.exif = tiff.exif?.map { entry in
                entry.0 == 0x9003 || entry.0 == 0x9004 ? (entry.0, .ascii(taken)) : entry
            }
        } else {
            tiff.exif = tiff.exif?.filter { $0.0 != 0x9003 && $0.0 != 0x9004 }
            tiff.gps = nil
        }
        let jpeg = Writer.JPEG(segments: [Writer.app0(), Writer.exif(tiff.bytes())])
        let path = tree.path(name)
        try Data(jpeg.bytes()).write(to: URL(fileURLWithPath: path))
        return path
    }

    /// The details the stand-in gives besides the date and the place.
    static var base: PhotoDetails {
        var details = PhotoDetails()
        details.cameraMake = "Example"
        details.orientation = 6
        return details
    }

    /// The stand-in for ImageIO: the date taken and its offset, and the place, read from the file's EXIF.
    static let reader: MetadataBatch.PhotoReader = { path in
        guard let data = FileManager.default.contents(atPath: path),
              let file = try? JPEGMetadataFile([UInt8](data))
        else { return nil }
        var details = base
        guard let segment = file.exifSegment else { return details }
        guard let block = try? EXIFBlock(
            Array(file.payload(segment).dropFirst(JPEGMetadataFile.exifHeader.count))
        )
        else { return nil }
        if let clock = block.text(0x9003, in: .exif) {
            details.dateTaken = PhotoDate(exif: clock, offset: block.text(0x9011, in: .exif))
        }
        details.location = location(in: block)
        return details
    }

    private static func location(in block: EXIFBlock) -> PhotoLocation? {
        func degrees(_ tag: UInt16) -> Double? {
            let parts = block.rationals(tag, in: .gps)
            guard parts.count == 3 else { return nil }
            return parts[0] + parts[1] / 60 + parts[2] / 3600
        }
        guard let latitude = degrees(0x0002), let longitude = degrees(0x0004) else { return nil }
        let south = block.text(0x0001, in: .gps) == "S"
        let west = block.text(0x0003, in: .gps) == "W"
        return PhotoLocation(
            latitude: south ? -latitude : latitude,
            longitude: west ? -longitude : longitude
        )
    }

    /// What the stand-in reads of the photo at `path`.
    static func read(_ path: String) throws -> PhotoDetails {
        try #require(reader(path))
    }

    static func store(in tree: TempTree, budget: ArchiveUndoBudget = .default) throws -> ArchiveUndoStore {
        ArchiveUndoStore(root: URL(fileURLWithPath: try tree.makeDir("store")), budget: budget)
    }

    /// The undo store as the queue gives it, with `live` the journal's copies.
    static func copy(_ store: ArchiveUndoStore, live: [String] = []) -> @Sendable () -> ComparedFileSave.UndoCopy? {
        { ComparedFileSave.UndoCopy(store: store, live: live) }
    }

    static func contents(_ paths: [String]) -> [Data?] {
        paths.map { FileManager.default.contents(atPath: $0) }
    }

    static func entry(_ path: String) throws -> FileEntry {
        try LocalBackend().stat(at: .local(path))
    }

    static func entries(_ paths: [String]) throws -> [FileEntry] {
        try paths.map(entry)
    }

    /// Reverts `steps` as one record through the journal's own encoding, then redoes it.
    static func undoAndRedo(_ steps: [UndoStep]) throws -> (undone: Bool, redone: () -> Bool) {
        let written = try JSONEncoder().encode(UndoRecord(label: .changeAttributes, steps: steps))
        let record = try JSONDecoder().decode(UndoRecord.self, from: written)
        let undone = UndoJournal.revert(record, using: LocalBackend()).succeeded
        return (undone, { UndoJournal.revert(record.inverted, using: LocalBackend()).succeeded })
    }
}
