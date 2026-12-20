import AppKit
import DirnexCore

/// The square a song's cover shows in, in Get Info's Audio tab (PLAN.md §M46 ▸ Slice 10), which takes a
/// picture: a file dropped on it or pasted into it, or a picture's bytes pasted.
///
/// **It is a key view**, so Tab reaches it, a click focuses it, ⌘V pastes into it and Delete takes the cover
/// away, as the buttons beside it do (``SoundCoverEditor``). A text field holding the focus takes ⌘V for
/// itself, which is why the square needs the focus of its own.
///
/// **A drop comes from another app.** Get Info is an app-modal window, so a pane behind it takes no mouse
/// while it is up: a picture in a pane is copied with ⌘C first, which puts its file on the board.
///
/// What the board offers is read here (``offer(from:)``), and what the picture is, by the core
/// (`SoundCover.taking`), once the editor has it off the main thread.
@MainActor
final class SoundCoverWell: NSView, NSMenuItemValidation {
    /// A picture offered: a file on this disk, or bytes another app put on the board.
    enum Offer: Equatable, Sendable {
        case file(URL)
        case data(Data)
    }

    /// The picture shown, `nil` for the placeholder.
    var image: NSImage? {
        didSet {
            needsDisplay = true
            setAccessibilityValue(image == nil ? placeholder : nil)
        }
    }

    /// What the square says while it shows no picture.
    var placeholder = "" {
        didSet {
            needsDisplay = true
            if image == nil { setAccessibilityValue(placeholder) }
        }
    }

    /// Whether Delete takes the cover away, as the Remove button beside it would.
    var canRemove = false
    /// Hears a picture dropped or pasted.
    var onOffer: ((Offer) -> Void)?
    /// Hears Delete.
    var onRemove: (() -> Void)?

    private var isDropTarget = false {
        didSet { needsDisplay = true }
    }

    static let jpegType = NSPasteboard.PasteboardType("public.jpeg")
    /// What a drop or a paste may carry. A TIFF is let in so the square can say it takes only a JPEG or a
    /// PNG, rather than refusing it without a word.
    static let offeredTypes: [NSPasteboard.PasteboardType] = [.fileURL, .png, jpegType, .tiff]

    init(side: CGFloat, label: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: side, height: side))
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: side),
            heightAnchor.constraint(equalToConstant: side)
        ])
        registerForDraggedTypes(Self.offeredTypes)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(label)
        focusRingType = .exterior
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    // MARK: - The board

    /// The picture `pasteboard` offers: its first file, else the bytes of a PNG, a JPEG or a TIFF.
    static func offer(from pasteboard: NSPasteboard) -> Offer? {
        let urls = pasteboard.readObjects(
            forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]
        ) as? [URL]
        if let url = urls?.first { return .file(url) }
        for type in [NSPasteboard.PasteboardType.png, jpegType, .tiff] {
            if let data = pasteboard.data(forType: type) { return .data(data) }
        }
        return nil
    }

    /// Takes what `pasteboard` offers, as a paste does.
    @discardableResult
    func take(from pasteboard: NSPasteboard) -> Bool {
        guard let offer = Self.offer(from: pasteboard) else { return false }
        onOffer?(offer)
        return true
    }

    // MARK: - Drawing

    override var isFlipped: Bool {
        true
    }

    override func draw(_ dirtyRect: NSRect) {
        let frame = bounds.insetBy(dx: 0.5, dy: 0.5)
        let shape = NSBezierPath(roundedRect: frame, xRadius: 6, yRadius: 6)
        if let image, image.size.width > 0, image.size.height > 0 {
            let scale = min(bounds.width / image.size.width, bounds.height / image.size.height)
            let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            let rect = NSRect(
                x: bounds.midX - size.width / 2,
                y: bounds.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
            image.draw(
                in: rect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: nil
            )
        } else {
            NSColor.quaternaryLabelColor.setFill()
            shape.fill()
            drawPlaceholder()
        }
        if isDropTarget {
            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5),
                xRadius: 6,
                yRadius: 6
            )
            ring.lineWidth = 3
            ring.stroke()
        } else if image == nil {
            NSColor.separatorColor.setStroke()
            shape.stroke()
        }
    }

    private func drawPlaceholder() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let text = NSAttributedString(string: placeholder, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: style
        ])
        let width = bounds.width - 12
        let height = text.boundingRect(
            with: NSSize(width: width, height: bounds.height),
            options: [.usesLineFragmentOrigin]
        ).height
        text.draw(with: NSRect(x: 6, y: (bounds.height - height) / 2, width: width, height: height), options: [
            .usesLineFragmentOrigin
        ])
    }

    override var focusRingMaskBounds: NSRect {
        bounds
    }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    // MARK: - Focus and keys

    override var acceptsFirstResponder: Bool {
        true
    }

    override var canBecomeKeyView: Bool {
        true
    }

    override func becomeFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        noteFocusRingMaskChanged()
        return super.resignFirstResponder()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    /// Delete and Forward Delete take the cover away; every other key goes on up the chain.
    override func keyDown(with event: NSEvent) {
        let deletes: [NSEvent.SpecialKey] = [.delete, .backspace, .deleteForward]
        if canRemove, event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           let key = event.specialKey, deletes.contains(key) {
            onRemove?()
            return
        }
        super.keyDown(with: event)
    }

    @objc func paste(_ sender: Any?) {
        take(from: .general)
    }

    @objc func delete(_ sender: Any?) {
        if canRemove { onRemove?() }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(paste(_:)): Self.offer(from: .general) != nil
        case #selector(delete(_:)): canRemove
        default: false
        }
    }

    // MARK: - Drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        isDropTarget = Self.offer(from: sender.draggingPasteboard) != nil
        return isDropTarget ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        isDropTarget = false
    }

    override func draggingEnded(_ sender: NSDraggingInfo) {
        isDropTarget = false
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        isDropTarget = false
        return take(from: sender.draggingPasteboard)
    }
}
