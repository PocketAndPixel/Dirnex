import AppKit
import DirnexCore

/// The Audio tab: a song's tags, its cover and its sound, read from its own headers (PLAN.md §M46 ▸
/// Slice 2), and a FLAC, MP3 or M4A song's tags as fields (Slice 6, ``SoundMetadataEditor``), the ones
/// with no row of their own in a table that edits (Slice 14, ``SoundOtherTagsEditor``).
///
/// The Video tab's sibling, on its terms (``AttributesController+Media``): last, so ⌘1 to ⌘4 keep the
/// four every item has; offered by the name and filled once the read is done; and never for a cloud
/// placeholder, which reading would download. A name is a film's or a song's, so an item has one of the
/// two tabs at most.
extension AttributesController {
    /// The names Get Info reads as sound. A `.mka` is Matroska and a `.wma` ASF, whose tags the core
    /// does not read yet: the first shows its sound and title, the second its sound alone.
    static let soundExtensions: Set<String> = ["flac", "mp3", "mp2", "m4a", "m4b", "mka", "wma"]

    /// Whether the item gets an Audio tab.
    var offersSoundTab: Bool { detailsKind == .sound }

    /// The tab's content: a note while the file is read, then its tags and its sound.
    func makeSoundTab() -> NSView {
        makeMediaTab(
            reading: FileDetailsKind.sound.readingNote,
            failure: FileDetailsKind.sound.failureNote,
            read: { [editable = canEditSound] in try SoundRead(url: $0, editable: editable) },
            pane: { $0.makeSoundPane($1) }
        )
    }

    /// Whether the song's tags can be changed here: a file on this disk, a share's included, whose bytes
    /// turn out to be FLAC, MPEG audio or MP4 (PLAN.md §M46 ▸ Slice 6). A `.mka` and a `.wma` are not.
    var canEditSound: Bool {
        snapshot.entry.path.backend == .local && canEdit
    }

    /// The cover and the tags on top, then the sound and what wrote it, then the tags with no row. A song
    /// that can be changed here has fields for its tags, and rows for the copyright and the publisher.
    private func makeSoundPane(_ read: SoundRead) -> NSView {
        let details = read.details
        var rows: [NSView] = []
        let image = read.cover.flatMap(NSImage.init(data:)).flatMap { $0.isValid ? $0 : nil }
        if let editing = read.editing {
            let cover = SoundCoverEditor(
                side: 128,
                original: image,
                originalPlaceholder: SoundCoverText.noCover,
                afterRemoval: read.afterRemoval.flatMap(NSImage.init(data:)).flatMap { $0.isValid ? $0 : nil },
                removedPlaceholder: SoundCoverText.noCover,
                canRemoveOriginal: editing.hasPictures,
                folder: snapshot.entry.path.parent.map { URL(
                    fileURLWithPath: $0.path,
                    isDirectory: true
                ) }
            )
            soundCover = cover
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Cover:",
                    comment: "Get Info's Audio tab: the picture the file carries, its album's cover."
                ),
                view: cover.makeView(noteWidth: Self.coverNoteWidth)
            ))
        } else if let image {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Cover:",
                    comment: "Get Info's Audio tab: the picture the file carries, its album's cover."
                ),
                view: Self.coverView(image)
            ))
        }
        // A Matroska file's title is its `Info`'s, which the tags leave out.
        var tags = details.tags
        if tags.title == nil { tags.title = details.title }
        let fields = SoundDetailsText.fields(tags)
        soundFields = fields
        if let editing = read.editing {
            let editor = SoundMetadataEditor(
                path: snapshot.entry.path.path,
                witness: editing.witness,
                metadata: editing.metadata
            )
            editor.cover = soundCover
            soundEditor = editor
            editor.onChange = { [weak self] in self?.refreshSaveEnabled() }
            rows += editor.makeRows()
            rows += SoundDetailsText.rights(tags).map(Self.soundRow)
        } else {
            rows += fields.map(Self.soundRow)
        }
        if !rows.isEmpty { rows.append(AttributeRow.separator()) }

        rows += makeFormatRows(details)
        if let track = details.tracks.first(where: { $0.kind == .audio }) {
            rows.append(AttributeRow.make(
                label: SoundDetailsText.soundLabel,
                value: SoundDetailsText.sound(track)
            ))
        }
        rows += makeProvenanceRows(details, includesTitle: false)

        if let table = makeOtherTags(read) {
            rows.append(AttributeRow.make(
                label: String(
                    localized: "Other tags:",
                    comment: "Get Info's Audio tab: the list of the tags that have no row of their own (ISRC, BPM)."
                ),
                view: table
            ))
        }
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// The tags with no row of their own: a table that edits for a song whose tags can be changed here, one
    /// with none included, so there is a place to add them; else the list as read, `nil` for none.
    private func makeOtherTags(_ read: SoundRead) -> NSView? {
        let width = AttributesControllerLayout.noteWidth - AttributeRow.labelWidth - 8
        if let tags = read.editing?.otherTags {
            let editor = SoundOtherTagsEditor(tags)
            soundEditor?.otherTags = editor
            return editor.makeView(width: width)
        }
        guard !read.details.tags.other.isEmpty else { return nil }
        let table = MediaTagTableController(entries: read.details.tags.other)
        mediaTagTable = table
        return table.makeView(width: width)
    }

    /// A row of the tab, its value on one line with the whole of it in the tooltip.
    private static func soundRow(_ field: SoundDetailsText.Field) -> NSView {
        let value = AttributeRow.valueField(SoundDetailsText.oneLine(field.value))
        value.toolTip = field.value
        return AttributeRow.make(label: field.label, field: value)
    }

    /// The width of the note beside the cover's square and its buttons.
    static let coverNoteWidth = AttributesControllerLayout.noteWidth - AttributeRow.labelWidth - 128 - 28

    /// The cover, fitted into a square the height of a few rows.
    private static func coverView(_ image: NSImage) -> NSView {
        let view = NSImageView(image: image)
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignTopLeft
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.widthAnchor.constraint(equalToConstant: 128),
            view.heightAnchor.constraint(equalToConstant: 128)
        ])
        return view
    }
}

/// What the Audio tab reads off the main thread: the details, the bytes of the picture it shows, and for a
/// song that can be changed here, its tags as the editor starts from. Quick View's Metadata tab reads a
/// song through it too, as one that cannot be (PLAN.md §M46 ▸ Slice 12).
struct SoundRead: Sendable {
    /// A cover bigger than this is not read for a 128-point square.
    static let coverLimit: UInt64 = 16 << 20

    struct Editing: Sendable {
        let metadata: SoundMetadata
        /// Taken before the read, so a write while the tab read the song is found at Save.
        let witness: ArchiveUndoWitness?
        /// Whether the song holds a picture, which Remove Cover takes away.
        let hasPictures: Bool
        /// The tags with no row of their own, `nil` where the song keeps them in a form the core does not
        /// write.
        let otherTags: SoundOtherTags?
    }

    let details: MediaDetails
    let cover: Data?
    /// The picture the tab shows once the cover is removed, for a song with more than one.
    let afterRemoval: Data?
    let editing: Editing?

    init(url: URL, editable: Bool) throws {
        let witness = ArchiveUndoWitness.current(ofFileAt: url.path)
        let source = try FileByteSource(url: url)
        details = try MediaDetails(source: source)
        cover = Self.data(of: SoundDetailsText.cover(details.tags), in: source)
        editing = editable && SoundMetadataSave.canEdit(fileAt: url.path)
            ? Editing(
                metadata: SoundMetadata(details.tags),
                witness: witness,
                hasPictures: !details.tags.pictures.isEmpty,
                otherTags: SoundMetadataSave.otherTags(fileAt: url.path)
            )
            : nil
        afterRemoval = editing == nil
            ? nil
            : Self.data(of: SoundDetailsText.coverAfterRemoval(details.tags), in: source)
    }

    private static func data(of picture: MediaPicture?, in source: FileByteSource) -> Data? {
        picture.flatMap { picture in
            picture.storedSize <= coverLimit ? try? picture.data(from: source) : nil
        }
    }
}
