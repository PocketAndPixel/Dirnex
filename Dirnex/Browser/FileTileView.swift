import AppKit
import DirnexCore

/// What a tile says about its file beside the picture, which arrives on its own (`applyRowIcon`).
///
/// One value, replaced whole. A tile is recycled from file to file, and a property that the next one
/// forgets to set would lend it the last one's tag dots. The list's `..` row did that for two milestones
/// (docs/NOTES.md ▸ Drawing rows and cells). Here `..` is a value with a name and nothing else.
struct FileTileContent: Equatable {
    var name = ""
    var isMarked = false
    /// A hidden file, once they are shown.
    var isDimmed = false
    /// The color a file-type rule gives it, or `nil`.
    var typeColor: NSColor?
    var tags: [FinderTag] = []
    var syncStatus: CloudSyncStatus?
    var gitStatus: GitFileStatus?
}

/// One tile of the grid: a picture, the name under it on up to two lines, and what a row in the list
/// shows of its file (PLAN.md §M47 Slice 4).
///
/// The mark, the file color, the dim and the badges mean what they do in `FileCellView`, and the ink they
/// add up to is one rule for both (`PanelPalette.restingInk`). The cursor fills the whole tile, as it fills
/// a whole row.
///
/// Laid out by frames and not by constraints, since a fast scroll through a big folder configures dozens a
/// second. How large the picture is follows from the tile's own height (`GridMetrics`).
final class FileTileView: NSView {
    /// How the cursor is drawn on this tile, if it is here.
    enum Cursor {
        case none
        /// The pane has the keyboard: the user's cursor color.
        case focused
        /// It does not: AppKit's own gray, which says that the focus is elsewhere (`PanelRowView`).
        case unfocused
    }

    var content = FileTileContent() {
        didSet { if content != oldValue { contentChanged() } }
    }

    var cursor = Cursor.none {
        didSet { if cursor != oldValue { applyStyle() } }
    }

    /// Whether a drop would land in the folder this tile stands for.
    var isDropTarget = false {
        didSet { if isDropTarget != oldValue { needsDisplay = true } }
    }

    var palette = PanelPalette.followSystem {
        didSet { if palette != oldValue { applyStyle() } }
    }

    let pictureView = NSImageView()
    let nameLabel = ExpandingLabel(labelWithString: "")
    let tagDots = TagDotsView()
    let syncBadge = SyncBadgeView()
    let gitBadge = GitBadgeView(gutterInset: 0)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        // A picture smaller than the square is drawn at its own size (`RowIcon.pictureSize`), so the view
        // never enlarges one. A type icon comes at the square's size (`FileIconProvider`).
        pictureView.imageScaling = .scaleProportionallyDown
        pictureView.leaveDropsToTheViewBelow()
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 2
        nameLabel.cell?.wraps = true
        nameLabel.lineBreakMode = .byWordWrapping
        nameLabel.cell?.truncatesLastVisibleLine = true
        for view in [pictureView, nameLabel, tagDots, syncBadge, gitBadge] as [NSView] {
            addSubview(view)
        }
        contentChanged()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Layout

    /// The badges sit at the end of the name's first line, in the order a row has them: the tag dots, the
    /// cloud, Git's letter. The name gives them the room, and has the tile's whole width without them.
    override func layout() {
        super.layout()
        let inner = bounds.insetBy(dx: GridMetrics.padding, dy: GridMetrics.padding)
        let side = GridMetrics.pictureSide(inTileOfHeight: bounds.height)
        pictureView.frame = NSRect(
            x: ((bounds.width - side) / 2).rounded(.down), y: inner.minY, width: side, height: side
        )
        let nameTop = GridMetrics.nameTop(inTileOfHeight: bounds.height)
        let lineHeight = GridMetrics.nameHeight / 2
        var trailing = inner.maxX
        for badge in [gitBadge, syncBadge, tagDots] as [NSView] {
            let size = badge.intrinsicContentSize
            trailing -= size.width
            badge.frame = NSRect(
                x: trailing,
                y: nameTop + ((lineHeight - size.height) / 2).rounded(),
                width: size.width,
                height: size.height
            )
        }
        let gap: CGFloat = trailing < inner.maxX ? 4 : 0
        nameLabel.frame = NSRect(
            x: inner.minX,
            y: nameTop,
            width: max(trailing - gap - inner.minX, 0),
            height: GridMetrics.nameHeight
        )
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        switch cursor {
        case .none: break
        case .focused: fill(with: palette.cursor ?? .selectedContentBackgroundColor)
        case .unfocused: fill(with: .unemphasizedSelectedContentBackgroundColor)
        }
        if isDropTarget { drawDropTarget() }
    }

    private func fill(with color: NSColor) {
        color.setFill()
        outline(inset: 0).fill()
    }

    /// The outline a drop into this folder gets, over the cursor's fill when it has that too, where the
    /// accent color may be the fill's own.
    private func drawDropTarget() {
        let color = cursor == .focused ? palette.cursorForeground : NSColor.controlAccentColor
        color.withAlphaComponent(0.2).setFill()
        color.setStroke()
        let path = outline(inset: 1)
        path.lineWidth = 2
        path.fill()
        path.stroke()
    }

    private func outline(inset: CGFloat) -> NSBezierPath {
        let radius = GridMetrics.cornerRadius - inset
        return NSBezierPath(
            roundedRect: bounds.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius
        )
    }

    // MARK: - The picture elsewhere

    /// Where the picture is drawn, which is less than its square for one that does not fill it.
    var pictureFrame: NSRect {
        let square = pictureView.frame
        guard let size = pictureView.image?.size, size.width > 0, size.height > 0 else { return square }
        let scale = min(square.width / size.width, square.height / size.height, 1)
        let drawn = NSSize(width: size.width * scale, height: size.height * scale)
        return NSRect(
            x: square.midX - drawn.width / 2, y: square.midY - drawn.height / 2,
            width: drawn.width, height: drawn.height
        )
    }

    /// What the pointer carries when this tile is dragged: all of it but the fill of the cursor, which
    /// stays in the pane, as a row's does.
    func dragPicture() -> NSDraggingImageComponent {
        let shown = (cursor, isDropTarget)
        (cursor, isDropTarget) = (.none, false)
        defer { (cursor, isDropTarget) = shown }
        let component = NSDraggingImageComponent(key: .icon)
        component.frame = bounds
        guard let bitmap = bitmapImageRepForCachingDisplay(in: bounds) else { return component }
        cacheDisplay(in: bounds, to: bitmap)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(bitmap)
        component.contents = image
        return component
    }

    private func contentChanged() {
        nameLabel.stringValue = content.name
        tagDots.tags = content.tags
        syncBadge.status = content.syncStatus
        syncBadge.toolTip = syncBadge.accessibilityText
        gitBadge.status = content.gitStatus
        gitBadge.toolTip = gitBadge.accessibilityText
        needsLayout = true
        applyStyle()
    }

    private func applyStyle() {
        // Each part rather than the tile, whose own drawing is the cursor's fill: that stays at full
        // strength on a hidden file, as the list's does.
        for part in subviews { part.alphaValue = content.isDimmed ? 0.5 : 1 }
        let size = NSFont.systemFontSize
        nameLabel.font = content.isMarked ? .boldSystemFont(ofSize: size) : .systemFont(ofSize: size)
        let resting = palette.restingInk(isMarked: content.isMarked, typeColor: content.typeColor)
        // The panel a hover or a held ⌘ floats knows nothing of the cursor's fill (`ExpandingLabel`).
        (nameLabel.cell as? ExpandingLabelCell)?.expansionInk = resting
        nameLabel.textColor = cursor == .focused ? palette.cursorForeground : resting
        gitBadge.isEmphasized = cursor == .focused
        gitBadge.emphasizedInk = palette.cursorForeground
        needsDisplay = true
    }
}
