import AppKit
import DirnexCore
import UniformTypeIdentifiers

/// A song's cover as Get Info's Audio tab lets a person change it (PLAN.md §M46 ▸ Slice 10): the square,
/// Choose… and Remove beside it, and a note saying why a picture offered was not taken.
///
/// **The square shows the cover Save will leave**: the song's own until a picture is taken, then that one,
/// and after Remove the picture the song will show once the cover is gone, its next picture, or nothing.
/// The edit is ``edit``, `nil` while nothing is changed, and the core writes it with the tags
/// (`SoundMetadataSave`, `SoundBatchEdit.cover`).
///
/// **One song or several.** For one song, Remove takes the cover the square shows, and does nothing to a
/// song with none. For several (``SoundBatchEditor``), the square starts empty, since the songs' covers are
/// not read, and Remove takes every song's cover.
///
/// **A picture is read off the main thread**, its size told before its bytes (`SoundCover.taking`), so a
/// film dropped by mistake is refused without reading it.
@MainActor
final class SoundCoverEditor: NSObject {
    /// What the square shows while nothing is changed: the song's cover, if it has one.
    let original: NSImage?
    /// What it says while it shows no picture and nothing is changed.
    let originalPlaceholder: String
    /// What it shows after Remove: the song's next picture, if it has one.
    let afterRemoval: NSImage?
    /// What it says after Remove with no picture left.
    let removedPlaceholder: String
    /// Whether there is anything for Remove to take while nothing is changed.
    let canRemoveOriginal: Bool
    /// Where Choose… opens: the song's folder, where most songs keep their cover's file.
    let folder: URL?

    /// The change Save writes, `nil` for none.
    private(set) var edit: SoundCoverEdit?
    /// Hears every change of ``edit``.
    var onChange: (() -> Void)?

    let well: SoundCoverWell
    let chooseButton = NSButton()
    let removeButton = NSButton()
    let note = NSTextField(wrappingLabelWithString: "")
    /// The read of the picture last offered, which a newer one replaces.
    private var reading: Task<Void, Never>?

    init(
        side: CGFloat,
        original: NSImage?,
        originalPlaceholder: String,
        afterRemoval: NSImage?,
        removedPlaceholder: String,
        canRemoveOriginal: Bool,
        folder: URL?
    ) {
        well = SoundCoverWell(side: side, label: SoundCoverText.label)
        self.original = original
        self.originalPlaceholder = originalPlaceholder
        self.afterRemoval = afterRemoval
        self.removedPlaceholder = removedPlaceholder
        self.canRemoveOriginal = canRemoveOriginal
        self.folder = folder
        super.init()
        chooseButton.title = SoundCoverText.choose
        chooseButton.bezelStyle = .push
        chooseButton.target = self
        chooseButton.action = #selector(choose(_:))
        removeButton.title = SoundCoverText.remove
        removeButton.bezelStyle = .push
        removeButton.target = self
        removeButton.action = #selector(remove(_:))
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.isSelectable = false
        well.onOffer = { [weak self] in self?.take($0) }
        well.onRemove = { [weak self] in self?.remove(nil) }
        show()
    }

    /// The square with its buttons and note beside it, the note `noteWidth` wide.
    func makeView(noteWidth: CGFloat) -> NSView {
        note.widthAnchor.constraint(equalToConstant: noteWidth).isActive = true
        let side = NSStackView(views: [chooseButton, removeButton, note])
        side.orientation = .vertical
        side.alignment = .leading
        side.spacing = 6
        let line = NSStackView(views: [well, side])
        line.orientation = .horizontal
        line.alignment = .top
        line.spacing = 12
        return line
    }

    // MARK: - Changing

    /// Takes the picture `offer` holds once it is read, or names why not.
    func take(_ offer: SoundCoverWell.Offer) {
        reading?.cancel()
        reading = Task { [weak self] in
            let result = await BlockingWork.run { Self.read(offer) }
            guard let self, !Task.isCancelled else { return }
            switch result {
            case let .success(cover): set(cover)
            case let .failure(refusal): refuse(refusal)
            }
        }
    }

    /// The picture in `offer`, read by the core.
    nonisolated static func read(_ offer: SoundCoverWell.Offer) -> Result<
        SoundCover,
        SoundCover.Refusal
    > {
        switch offer {
        case let .file(url): SoundCover.taking(fileAt: url.path)
        case let .data(data): SoundCover.taking(data)
        }
    }

    func set(_ cover: SoundCover) {
        edit = .set(cover)
        show()
        onChange?()
    }

    /// Takes the cover the square shows away: a picture taken goes back to none, and the song's own cover
    /// is removed, where there is one.
    @objc func remove(_ sender: Any?) {
        reading?.cancel()
        switch edit {
        case .set: edit = canRemoveOriginal ? .remove : nil
        case nil where canRemoveOriginal: edit = .remove
        case .remove, nil: return
        }
        show()
        onChange?()
    }

    /// Puts the square back as the song has it, with no change.
    func reset() {
        reading?.cancel()
        edit = nil
        show()
    }

    /// Asks for a picture's file in place of the open panel, for a test.
    var askForFile: ((@escaping (URL?) -> Void) -> Void)?

    @objc func choose(_ sender: Any?) {
        let answer: (URL?) -> Void = { [weak self] url in
            if let url { self?.take(.file(url)) }
        }
        if let askForFile {
            askForFile(answer)
        } else {
            showOpenPanel(answer)
        }
    }

    private func showOpenPanel(_ answer: @escaping (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = folder
        panel.prompt = SoundCoverText.choosePrompt
        let done: (NSApplication.ModalResponse) -> Void = { response in
            answer(response == .OK ? panel.url : nil)
        }
        if let window = well.window {
            panel.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(panel.runModal())
        }
    }

    // MARK: - Showing

    private func show() {
        switch edit {
        case let .set(cover):
            well.image = NSImage(data: cover.data)
        case .remove:
            well.image = afterRemoval
            well.placeholder = removedPlaceholder
        case nil:
            well.image = original
            well.placeholder = originalPlaceholder
        }
        let removable = switch edit {
        case .set: true
        case .remove: false
        case nil: canRemoveOriginal
        }
        removeButton.isEnabled = removable
        well.canRemove = removable
        note.stringValue = SoundCoverText.hint
        note.textColor = .secondaryLabelColor
    }

    private func refuse(_ refusal: SoundCover.Refusal) {
        note.stringValue = SoundCoverText.refusal(refusal)
        note.textColor = .systemOrange
    }
}

/// The words of the cover's square and its buttons.
enum SoundCoverText {
    static var label: String {
        String(
            localized: "Cover",
            comment: "Get Info's Audio tab: VoiceOver's name for the square showing the song's cover picture."
        )
    }

    static var choose: String {
        String(
            localized: "Choose Picture…",
            comment: "Get Info's Audio tab: button beside the cover that opens a file picker for a JPEG or PNG."
        )
    }

    static var choosePrompt: String {
        String(
            localized: "Use as Cover",
            comment: "Get Info's Audio tab: the open panel's button that takes the chosen picture as the cover."
        )
    }

    static var remove: String {
        String(
            localized: "Remove Cover",
            comment: "Get Info's Audio tab: button beside the cover that takes the song's cover picture away."
        )
    }

    static var hint: String {
        String(
            localized: "Drop, paste or choose a JPEG or PNG picture.",
            comment: "Get Info's Audio tab, beside the cover: the ways to give the song a new cover picture."
        )
    }

    static var noCover: String {
        String(
            localized: "No cover",
            comment: "Get Info's Audio tab: the empty cover square of a song with no cover picture."
        )
    }

    static var eachSongsOwn: String {
        String(
            localized: "As each song has it",
            comment: "Get Info's Audio tab for several songs: the cover square while their covers are left alone."
        )
    }

    static var eachRemoved: String {
        String(
            localized: "Each song’s cover removed",
            comment: "Get Info's Audio tab for several songs: the cover square after Remove Cover."
        )
    }

    /// Why a picture offered was not taken.
    static func refusal(_ refusal: SoundCover.Refusal) -> String {
        switch refusal {
        case .tooLarge:
            let limit = AttributeFormatting.byteSize(Int64(SoundCover.limit))
            return String(
                localized: "Larger than \(limit), too large for a cover.",
                comment: "Get Info's Audio tab, beside the cover: a picture over the size limit, such as \"16 MB\"."
            )
        case .notPicture:
            return String(
                localized: "Only a JPEG or a PNG picture can be a cover.",
                comment: "Get Info's Audio tab, beside the cover: a picture offered that is neither JPEG nor PNG."
            )
        case .unreadable:
            return String(
                localized: "Couldn’t read the picture.",
                comment: "Get Info's Audio tab, beside the cover: a file offered as the cover that could not be read."
            )
        }
    }
}
