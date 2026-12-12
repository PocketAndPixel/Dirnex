import AppKit
import AVFoundation
import DirnexCore

/// The subtitles over the core's player's picture (PLAN.md §M45 ▸ Slice 4): the cues showing, centred
/// near the bottom of the picture rather than of the view, so a wide film's lines sit on it and not on
/// the black bar under it.
///
/// White on a black outline with a shadow, which reads over any picture, in a size that follows the
/// picture's height as Quick View changes size. The outline and its shadow are drawn first and the
/// letters over them: drawn in one go, the shadow lay over every letter and greyed it, so a line had
/// no pure white in it at all (PLAN.md §M45 ▸ Slice 5). Italics, bold and underline are the cue's own;
/// nothing else of a cue's styling is kept (`SubtitleText`). Drawn here rather than by a text field,
/// whose insets would move the lines off the place worked out for them, and it takes no clicks.
///
/// A PGS track's cue is a picture, drawn where the disc put it, as large as the disc's frame is on the
/// picture (`pictureDrawings`, §M45 ▸ Slice 8).
@MainActor
final class QuickViewSubtitleView: NSView {
    /// The cues drawn, earliest first.
    private(set) var cues: [SubtitleCue] = []
    /// The pictures of a PGS cue among them, ready to draw, with their places on the disc's frame.
    private var images: [PictureImage] = []
    /// The picture's size as it is shown, which places the lines on it; `nil` draws them on the whole
    /// view.
    var pictureSize: CGSize? {
        didSet { if pictureSize != oldValue { needsDisplay = true } }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Draw `cues`, or nothing for none.
    func show(_ cues: [SubtitleCue]) {
        guard cues != self.cues else { return }
        self.cues = cues
        images = cues.compactMap(\.picture).flatMap(PictureImage.images)
        isHidden = cues.isEmpty
        let text = Self.plainText(cues)
        // A picture has no text to read out.
        setAccessibilityElement(!text.isEmpty)
        setAccessibilityValue(text)
        needsDisplay = true
    }

    /// The lines take no clicks: the surface's own hit test decides what the mouse reaches.
    override func hitTest(_: NSPoint) -> NSView? { nil }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    /// Where the picture is drawn in the view: its size fitted inside, as the display layer's
    /// `.resizeAspect` fits it.
    var pictureRect: NSRect {
        guard let pictureSize, pictureSize.width > 0, pictureSize.height > 0 else { return bounds }
        return AVMakeRect(aspectRatio: pictureSize, insideRect: bounds)
    }

    /// The pictures of a PGS cue as drawn now. Internal, for the tests.
    var pictureDrawings: [PictureDrawing] {
        Self.place(images, picture: pictureRect, bounds: bounds)
    }

    /// The cues as drawn: the letters, their outline drawn under them, and where.
    struct Drawing {
        let text: NSAttributedString
        let outline: NSAttributedString
        let rect: NSRect
    }

    /// The cues of text as drawn now. Internal, for the tests.
    var drawing: Drawing? {
        guard cues.contains(where: { !$0.lines.isEmpty }) else { return nil }
        let picture = pictureRect
        let fontSize = Self.fontSize(forPictureHeight: picture.height)
        let text = Self.attributed(cues, fontSize: fontSize)
        let width = picture.width * 0.9
        let bounding = text.boundingRect(
            with: NSSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        )
        let size = NSSize(width: ceil(bounding.width) + 4, height: ceil(bounding.height) + 4)
        let rect = NSRect(
            x: picture.midX - size.width / 2,
            y: picture.minY + max(6, picture.height * 0.05),
            width: size.width,
            height: size.height
        )
        return Drawing(
            text: text,
            outline: Self.attributed(cues, fontSize: fontSize, outline: true),
            rect: rect
        )
    }

    override func draw(_ dirtyRect: NSRect) {
        if !images.isEmpty, let context = NSGraphicsContext.current?.cgContext {
            context.interpolationQuality = .high
            for drawing in pictureDrawings {
                context.draw(drawing.image, in: drawing.rect)
            }
        }
        guard let drawing else { return }
        for text in [drawing.outline, drawing.text] {
            text.draw(
                with: drawing.rect.insetBy(dx: 2, dy: 2),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            )
        }
    }

    /// About a twentieth of the picture's height, as a television's subtitles take, and never below 12.
    static func fontSize(forPictureHeight height: CGFloat) -> CGFloat {
        max(12, (height * 0.045).rounded())
    }

    /// `cues`' lines, each cue's below the one before, centred, in `fontSize` with their styles: in white,
    /// or with `outline` as the black outline and shadow drawn under them, laid out the same.
    static func attributed(_ cues: [SubtitleCue], fontSize: CGFloat, outline: Bool = false) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        var look: [NSAttributedString.Key: Any] = [.foregroundColor: NSColor.white]
        if outline {
            let shadow = NSShadow()
            shadow.shadowColor = .black
            shadow.shadowBlurRadius = max(2, fontSize / 10)
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            // Negative fills the glyphs as well as outlining them, by this percent of the size; half of
            // it lies outside the letters drawn over it. 12 closed up the gaps between letters.
            look = [
                .foregroundColor: NSColor.black,
                .strokeColor: NSColor.black,
                .strokeWidth: -8.0,
                .shadow: shadow
            ]
        }
        let text = NSMutableAttributedString()
        for line in cues.flatMap(\.lines) {
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            for run in line {
                var attributes = look
                attributes[.font] = font(run.style, size: fontSize)
                attributes[.paragraphStyle] = paragraph
                if run.style.contains(.underline) {
                    attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
                }
                text.append(NSAttributedString(string: run.text, attributes: attributes))
            }
        }
        return text
    }

    /// The system font at `size`, medium or bold, upright or italic.
    static func font(_ style: SubtitleStyle, size: CGFloat) -> NSFont {
        let font = NSFont.systemFont(ofSize: size, weight: style.contains(.bold) ? .bold : .medium)
        guard style.contains(.italic) else { return font }
        let italic = font.fontDescriptor.withSymbolicTraits(.italic)
        return NSFont(descriptor: italic, size: size) ?? font
    }

    /// The cues' text without styles, for VoiceOver.
    static func plainText(_ cues: [SubtitleCue]) -> String {
        cues.flatMap(\.lines).map { $0.map(\.text).joined() }.joined(separator: "\n")
    }
}
