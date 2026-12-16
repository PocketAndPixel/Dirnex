import Foundation

/// What saving an edit of a Matroska file's metadata takes (PLAN.md §M46 ▸ Slice 4): nothing, a few
/// patches in its head, or a rewrite of the whole file.
public enum MatroskaEditPlan: Equatable, Sendable {
    /// The edit changes nothing in the file.
    case unchanged
    /// The edit fits in the room the head has, and is these patches.
    case inPlace([FilePatch])
    /// The head has no room for the edit, so the file is written again whole, which Save asks first.
    case rewrite(MatroskaRewrite)

    /// The most an edit in place writes. The undo journal keeps every byte of it, twice; past this the
    /// file is rewritten, with the old one kept in the undo store instead. A film's head elements are a
    /// few kilobytes, so only an attachment moved by the edit comes near it.
    static let inPlaceLimit = 256 * 1024

    /// The plan for giving `file` the metadata `edited`.
    public init(_ edited: MatroskaMetadata, for file: MatroskaFile) throws {
        let original = MatroskaMetadata(file).normalized
        let edited = edited.normalized
        guard original != edited else {
            self = .unchanged
            return
        }
        var layout = try MatroskaHeadLayout.read(file)
        if original.title != edited.title {
            guard let index = layout.index(of: MatroskaHeadEdit.infoID) else {
                throw MatroskaEditRefusal.unusualLayout
            }
            var info = try layout.node(at: index, opening: [MatroskaHeadEdit.infoID])
            try MatroskaHeadEdit.setTitle(edited.title, in: &info)
            layout.items[index].base = info.encoded
        }
        if original.tracks != edited.tracks {
            guard let index = layout.index(of: MatroskaHeadEdit.tracksID) else {
                throw MatroskaEditRefusal.unusualLayout
            }
            var tracks = try layout.node(
                at: index,
                opening: [MatroskaHeadEdit.tracksID, MatroskaHeadEdit.trackEntryID]
            )
            try MatroskaHeadEdit.edit(&tracks, from: original, to: edited)
            layout.items[index].base = tracks.encoded
        }
        let edits = layout
        if let placements = layout.layOutInPlace(),
           let patches = try layout.patches(placements: placements, source: file.source),
           patches.byteCount <= Self.inPlaceLimit {
            self = patches.isEmpty ? .unchanged : .inPlace(patches)
            return
        }
        self = try .rewrite(MatroskaRewrite(layout: edits, file: file))
    }

    /// Whether Save would write the file again whole.
    public var rewritesFile: Bool {
        if case .rewrite = self { return true }
        return false
    }
}
