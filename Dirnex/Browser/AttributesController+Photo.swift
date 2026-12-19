import AppKit
import DirnexCore
import ImageIO
import UniformTypeIdentifiers

/// The Image tab: what a photo says of itself, its camera, when and where it was taken, and its words
/// (PLAN.md §M46 ▸ Slice 3).
///
/// The Video and Audio tabs' sibling, on their terms (``AttributesController+Media``): last, so ⌘1 to
/// ⌘4 keep the four every item has; offered by the name and filled once the read is done; and never for
/// a cloud placeholder, which reading would download. ImageIO reads the file here and the core reads
/// ImageIO's answer (`PhotoDetails`), so a photo reads alike whichever format holds it.
extension AttributesController {
    /// The names Get Info reads as pictures: every one ImageIO says it reads, RAW files among them, which
    /// a list of our own would fall behind as macOS adds formats.
    static let photoExtensions: Set<String> = {
        let identifiers = CGImageSourceCopyTypeIdentifiers() as? [String] ?? []
        return Set(
            identifiers.flatMap { UTType($0)?.tags[.filenameExtension] ?? [] }.map { $0.lowercased() }
        )
    }()

    /// Whether the item gets an Image tab.
    var offersPhotoTab: Bool {
        snapshot.entry.kind == .file && !snapshot.entry.isDataless && !snapshot.isSymlink
            && Self.photoExtensions.contains(
                (snapshot.entry.name as NSString).pathExtension.lowercased()
            )
    }

    /// The tab's content: a note while the file is read, then what it says.
    func makePhotoTab() -> NSView {
        makeMediaTab(
            reading: String(
                localized: "Reading the picture’s details…",
                comment: "Get Info's Image tab, while the photo's metadata is being read."
            ),
            failure: String(
                localized: "Couldn’t read this picture’s details.",
                comment: "Get Info's Image tab, when the file is damaged or not the picture its name says."
            ),
            read: { [editable = canEditPhoto] in try PhotoRead(url: $0, editable: editable) },
            pane: { $0.makePhotoPane($1) }
        )
    }

    /// Whether the photo's metadata can be changed here: a file on this disk, a share's included, whose
    /// bytes turn out to be a JPEG, a HEIC, a PNG or a TIFF (PLAN.md §M46 ▸ Slices 5 and 11).
    var canEditPhoto: Bool {
        snapshot.entry.path.backend == .local && canEdit
    }

    /// The rows in their groups, a line between two groups, and Show in Maps under the place. A photo that
    /// can be changed here has fields for its words, date and place instead of their rows.
    private func makePhotoPane(_ read: PhotoRead) -> NSView {
        let details = read.details
        let sections = PhotoDetailsText.sections(details)
        photoFields = sections.flatMap(\.self)
        if let editing = read.editing {
            return makePhotoEditingPane(details, editing: editing)
        }
        var rows: [NSView] = []
        for section in sections {
            if !rows.isEmpty { rows.append(AttributeRow.separator()) }
            for field in section {
                rows.append(Self.detailRow(field))
                if field.label == PhotoDetailsText.placeLabel, let location = details.location {
                    rows.append(AttributeRow.make(label: "", control: mapsButton(for: location)))
                }
            }
        }
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// The words, the date and the place as fields, then the camera's and the picture's rows. A TIFF of
    /// several pages says first that a change goes into every one.
    private func makePhotoEditingPane(_ details: PhotoDetails, editing: PhotoRead.Editing) -> NSView {
        let editor = PhotoMetadataEditor(
            path: snapshot.entry.path.path,
            witness: editing.witness,
            details: details,
            fallbackDate: snapshot.attributes.modificationDate
        )
        photoEditor = editor
        editor.onChange = { [weak self] in self?.refreshSaveEnabled() }
        let maps = mapsButton(for: details.location)
        let name = snapshot.entry.name
        editor.onPlaceChange = { [weak self, weak maps] place in
            self?.mapsURL = place.flatMap { PhotoDetailsText.mapsURL($0, name: name) }
            maps?.isEnabled = place != nil
        }
        var rows: [NSView] = []
        if !details.laterPages.isEmpty {
            rows.append(AttributeRow.note(
                PhotoPagesQuestion.note(pages: details.laterPages.count + 1)
            ))
        }
        rows += editor.makeWordRows()
        rows.append(AttributeRow.separator())
        rows += editor.makeWhenRows(maps: maps)
        for section in [PhotoDetailsText.camera(details), PhotoDetailsText.picture(details)] where !section.isEmpty {
            rows.append(AttributeRow.separator())
            rows += section.map { Self.detailRow($0) }
        }
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// A row of a details tab, its value on one line with the whole of it, or `toolTip`, in the tooltip.
    /// The Image, PDF and App tabs build their rows with it.
    static func detailRow(
        _ field: PhotoDetailsText.Field,
        toolTip: String? = nil,
        wraps: Bool = false
    ) -> NSView {
        let text = SoundDetailsText.oneLine(field.value)
        // A wrapped value is all on screen, so it has a tooltip only where one says something more.
        let value = wraps ? AttributeRow.wrappingValueField(text) : AttributeRow.valueField(text)
        value.toolTip = wraps ? toolTip : toolTip ?? field.value
        return AttributeRow.make(label: field.label, field: value)
    }

    /// The button that opens the place in Maps.
    private func mapsButton(for location: PhotoLocation?) -> NSButton {
        let button = NSButton(
            title: String(
                localized: "Show in Maps",
                comment: "Get Info's Image tab: the button that opens the photo's place in the Maps app."
            ),
            target: self,
            action: #selector(showPhotoInMaps(_:))
        )
        button.bezelStyle = .push
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        mapsURL = location.flatMap { PhotoDetailsText.mapsURL($0, name: snapshot.entry.name) }
        return button
    }

    @objc func showPhotoInMaps(_: Any?) {
        guard let mapsURL else { return }
        NSWorkspace.shared.open(mapsURL)
    }
}

/// What the Image tab reads off the main thread: ImageIO's answer for the picture shown, read into the
/// core's terms there, so no dictionary crosses to the main thread; and for a photo that can be changed
/// here, what its editor needs besides.
struct PhotoRead: Sendable {
    struct Editing: Sendable {
        /// Taken before the read, so a write while the tab read the photo is found at Save.
        let witness: ArchiveUndoWitness?
    }

    let details: PhotoDetails
    let editing: Editing?

    init(url: URL, editable: Bool) throws {
        let witness = ArchiveUndoWitness.current(ofFileAt: url.path)
        guard let details = Self.details(at: url) else { throw CocoaError(.fileReadCorruptFile) }
        self.details = details
        editing = editable && PhotoMetadataSave.canEdit(fileAt: url.path)
            ? Editing(witness: witness)
            : nil
    }

    /// ImageIO's reading of the picture at `url`, `nil` where it reads none, with every page of a TIFF in
    /// it. The save reads the photo back through this too, so a save lands only where the tab will read
    /// it as asked.
    static func details(at url: URL) -> PhotoDetails? {
        // No cache: the tab reads the headers once and never draws the picture.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
        let count = CGImageSourceGetCount(source)
        // A HEIF's picture is its primary one, which need not be the first.
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard count > 0, index < count,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [
                  String: Any
              ]
        else { return nil }
        let contents = CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]
        var details = PhotoDetails(
            properties: properties,
            fileContents: contents,
            imageIndex: index,
            imageCount: count
        )
        // A TIFF's later pictures are pages an edit goes into; any other format's are an animation's
        // frames or stand beside the one shown. 1 000 pages read in 0.4 s (measured 2026-12-19).
        if CGImageSourceGetType(source) as String? == UTType.tiff.identifier, index == 0, count > 1 {
            details.laterPages = (1..<count).compactMap { page in
                (CGImageSourceCopyPropertiesAtIndex(source, page, nil) as? [String: Any]).map {
                    PhotoDetails(
                        properties: $0,
                        fileContents: contents,
                        imageIndex: page,
                        imageCount: count
                    )
                }
            }
        }
        return details
    }
}
