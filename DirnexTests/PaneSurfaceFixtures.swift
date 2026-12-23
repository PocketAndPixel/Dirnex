import AppKit
import DirnexCore

@testable import Dirnex

/// The least a view can be and still draw a pane: 100 rows, six to a page, and nothing on screen.
final class PlainSurface: NSView, PaneSurface {
    weak var inputDelegate: (any PaneSurfaceInput)?
    var forceClick = ForceClickRecognizer()
    let recorder = KeyRecorder()
    let rowCount = 100
    private(set) var cursorRow = 0
    let pageStep = 6
    let visibleRows = 0..<0
    let iconSize: CGFloat = 16
    private(set) var scrolledTo: [Int] = []
    /// The key codes the pane left to the view.
    private(set) var leftToTheView: [UInt16] = []

    init() {
        super.init(frame: .zero)
        inputDelegate = recorder
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func keyDown(with event: NSEvent) {
        if !takesKey(event) { leftToTheView.append(event.keyCode) }
    }

    func placeCursor(onRow row: Int?) { cursorRow = row ?? -1 }
    func scrollRowToVisible(_ row: Int) { scrolledTo.append(row) }
    func reloadRows() {}
    func reloadRow(_ row: Int) {}
    func rect(ofRow row: Int) -> NSRect { .zero }
    func iconView(atRow row: Int) -> NSImageView? { nil }
    func nameField(atRow row: Int, makeIfNecessary: Bool) -> NSTextField? { nil }
}

/// Everything a list tells its pane, by name and in order.
@MainActor
final class KeyRecorder: PaneSurfaceInput {
    var calls: [String] = []
    var minimumRow = 0
    var takesQuickViewSteps = false
    var takesQuickViewScrolls = false
    var takesTreeArrows = false
    /// What a drag of the marked set carries, or `nil` for a row dragged alone.
    var markedWriters: [any NSPasteboardWriting]?
    /// What a rectangle drawn over the rows said, apart from the rest.
    var rectangles: [MarkingRectangle] = []

    func paneSurfaceOpenSelection(_ surface: any PaneSurface) { calls.append("open") }
    func paneSurfaceOpenSelectionInOtherPane(_ surface: any PaneSurface) { calls.append(
        "openInOtherPane"
    ) }
    func paneSurface(_ surface: any PaneSurface, didCommandDoubleClickRow row: Int) {
        calls.append("commandDoubleClick \(row)")
    }

    func paneSurfaceGoToParent(_ surface: any PaneSurface) { calls.append("goToParent") }
    func paneSurfaceBackspace(_ surface: any PaneSurface) { calls.append("backspace") }
    func paneSurfaceCancel(_ surface: any PaneSurface) { calls.append("cancel") }
    func paneSurface(_ surface: any PaneSurface, didType text: String) { calls.append("type \(text)") }
    func paneSurfaceToggleMarkAndAdvance(_ surface: any PaneSurface) { calls.append("toggleMark") }
    func paneSurfaceSwitchPanel(_ surface: any PaneSurface) { calls.append("switchPanel") }
    func paneSurfaceMarkAll(_ surface: any PaneSurface) { calls.append("markAll") }
    func paneSurfaceInvertMarks(_ surface: any PaneSurface) { calls.append("invertMarks") }
    func paneSurfaceSelectByPattern(_ surface: any PaneSurface) { calls.append("selectByPattern") }
    func paneSurfaceDeselectByPattern(_ surface: any PaneSurface) { calls.append("deselectByPattern") }
    func paneSurfaceToggleQuickLook(_ surface: any PaneSurface) { calls.append("quickLook") }
    func paneSurface(_ surface: any PaneSurface, stepQuickViewCursorBy delta: Int) -> Bool {
        calls.append("step \(delta)")
        return takesQuickViewSteps
    }

    func paneSurface(_ surface: any PaneSurface, scrollQuickView move: QuickViewScroll) -> Bool {
        calls.append("scroll \(move)")
        return takesQuickViewScrolls
    }

    func paneSurfaceExpandOrStepIn(_ surface: any PaneSurface) -> Bool {
        calls.append("expand")
        return takesTreeArrows
    }

    func paneSurfaceCollapseOrStepOut(_ surface: any PaneSurface) -> Bool {
        calls.append("collapse")
        return takesTreeArrows
    }

    func paneSurfaceMinimumCursorRow(_ surface: any PaneSurface) -> Int { minimumRow }
    func paneSurface(_ surface: any PaneSurface, functionKey number: Int) -> Bool {
        calls.append("functionKey \(number)")
        return true
    }

    func paneSurfaceEditPath(_ surface: any PaneSurface) { calls.append("editPath") }
    func paneSurfaceNewFolder(_ surface: any PaneSurface) { calls.append("newFolder") }
    func paneSurfaceDeleteToTrash(_ surface: any PaneSurface) { calls.append("trash") }
    func paneSurfaceDeletePermanently(_ surface: any PaneSurface) { calls.append("deletePermanently") }
    /// Not recorded: the table reports it to its delegate, never to its pane.
    func paneSurfaceCursorDidMove(_ surface: any PaneSurface) {}
    func paneSurface(_ surface: any PaneSurface, didDoubleClickRow row: Int) {
        calls.append("doubleClick \(row)")
    }

    func paneSurfaceDidBecomeFirstResponder(_ surface: any PaneSurface) { calls.append(
        "firstResponder"
    ) }
    func paneSurface(_ surface: any PaneSurface, menuForRow row: Int) -> NSMenu? {
        calls.append("menu \(row)")
        return nil
    }

    func paneSurface(
        _ surface: any PaneSurface, didClickRow row: Int, modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        calls.append("click \(row)")
        return !modifiers.isEmpty
    }

    func paneSurface(_ surface: any PaneSurface, didForceClickRow row: Int) {
        calls.append("forceClick \(row)")
    }

    func paneSurface(_ surface: any PaneSurface, didHoverRow row: Int) {}
    func paneSurface(
        _ surface: any PaneSurface, dragWritersFromRow row: Int
    ) -> [any NSPasteboardWriting]? { markedWriters }
    func paneSurface(
        _ surface: any PaneSurface, didBegin session: NSDraggingSession, fromRow row: Int
    ) {}
    func paneSurfaceDraggingSessionMoved(_ surface: any PaneSurface) { calls.append("dragMoved") }
    func paneSurface(_ surface: any PaneSurface, didEndDragWith operation: NSDragOperation) {
        calls.append("dragEnded \(operation.rawValue)")
    }

    func paneSurface(_ surface: any PaneSurface, marking rectangle: MarkingRectangle) {
        rectangles.append(rectangle)
    }
}
