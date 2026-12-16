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
            read: PhotoRead.init(url:),
            pane: { $0.makePhotoPane($1.details) }
        )
    }

    /// The rows in their groups, a line between two groups, and Show in Maps under the place.
    private func makePhotoPane(_ details: PhotoDetails) -> NSView {
        let sections = PhotoDetailsText.sections(details)
        photoFields = sections.flatMap(\.self)
        var rows: [NSView] = []
        for section in sections {
            if !rows.isEmpty { rows.append(AttributeRow.separator()) }
            for field in section {
                let value = AttributeRow.valueField(SoundDetailsText.oneLine(field.value))
                value.toolTip = field.value
                rows.append(AttributeRow.make(label: field.label, field: value))
                if field.label == PhotoDetailsText.placeLabel, let location = details.location {
                    rows.append(AttributeRow.make(label: "", control: mapsButton(for: location)))
                }
            }
        }
        return AttributeRow.pane(rows, width: Self.contentWidth)
    }

    /// The button that opens the place in Maps.
    private func mapsButton(for location: PhotoLocation) -> NSButton {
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
        mapsURL = PhotoDetailsText.mapsURL(location, name: snapshot.entry.name)
        return button
    }

    @objc func showPhotoInMaps(_: Any?) {
        guard let mapsURL else { return }
        NSWorkspace.shared.open(mapsURL)
    }
}

/// What the Image tab reads off the main thread: ImageIO's answer for the picture shown, read into the
/// core's terms there, so no dictionary crosses to the main thread.
private struct PhotoRead: Sendable {
    let details: PhotoDetails

    init(url: URL) throws {
        // No cache: the tab reads the headers once and never draws the picture.
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let count = CGImageSourceGetCount(source)
        // A HEIF's picture is its primary one, which need not be the first.
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard count > 0, index < count,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [
                  String: Any
              ]
        else { throw CocoaError(.fileReadCorruptFile) }
        let contents = CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]
        details = PhotoDetails(
            properties: properties,
            fileContents: contents,
            imageIndex: index,
            imageCount: count
        )
    }
}
