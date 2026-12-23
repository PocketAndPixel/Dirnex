import AppKit
import DirnexCore

/// A press in the grid while the button is down, and what it may still become.
///
/// `NSTableView` runs a loop of its own from the press to the release, so the list hears about a press
/// once it is over. The grid gets the press, the drags and the release one by one, and this is what it
/// remembers in between.
struct GridPress {
    /// How far the pointer goes before a press is a drag. A hand moves a point or two while it clicks.
    static let dragDistance: CGFloat = 4

    /// The tile pressed, or `nil` for the space between tiles.
    let row: Int?
    let event: NSEvent

    /// The second click of a double-click, which opens the tile when it is let go, as in the list.
    var opensWhenReleased = false

    /// The press went on into a Force Click. Answered when the button comes up, as in the list, so that
    /// a name never opens for typing with the button still down.
    var isForceClick = false

    func isDrag(at other: NSEvent) -> Bool {
        let from = event.locationInWindow
        let to = other.locationInWindow
        return hypot(to.x - from.x, to.y - from.y) >= Self.dragDistance
    }
}

/// What a press does in the grid (PLAN.md §M47 Slices 4 and 5): a click, a second click, a Force Click,
/// a drag of the tile, or a rectangle where there is no tile.
extension GridPaneView {
    /// What a press means in any file pane first (`takesPress`), and a plain click on a tile moves the
    /// cursor there, without scrolling: the tile is under the pointer, and should stay there.
    override func mouseDown(with event: NSEvent) {
        press = nil
        let row = row(at: event)
        let isTaken = takesPress(event, onRow: row)
        // Between the tiles a rectangle can begin, whatever keys are held.
        if row < 0 { press = GridPress(row: nil, event: event) }
        if isTaken { return }
        window?.makeFirstResponder(self)
        placeCursor(onRow: row)
        press = GridPress(row: row, event: event, opensWhenReleased: event.clickCount == 2)
    }

    override func mouseDragged(with event: NSEvent) {
        if rectangle != nil {
            drawRectangle(to: event)
            return
        }
        guard let press, press.isDrag(at: event) else { return }
        self.press = nil
        // Pressing hard in the middle of a drag must not rename the tile after the drop.
        forceClick.disarm()
        if let row = press.row {
            beginDrag(ofRow: row, from: press.event)
        } else {
            beginRectangle(from: press.event)
            drawRectangle(to: event)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if rectangle != nil {
            endRectangle(.ended)
            return
        }
        guard let press else { return }
        self.press = nil
        guard let row = press.row else { return }
        if press.isForceClick {
            inputDelegate?.paneSurface(self, didForceClickRow: row)
        } else if press.opensWhenReleased, self.row(at: event) == row {
            inputDelegate?.paneSurface(self, didDoubleClickRow: row)
        }
    }

    // MARK: - Force Click

    override func pressureChange(with event: NSEvent) {
        super.pressureChange(with: event)
        pressureReached(stage: event.stage)
    }

    /// A press reached pressure `stage`. Held until the button is up while it is still down, and passed
    /// on at once when it is not. Tests call it, because no pressure event can be made.
    func pressureReached(stage: Int) {
        guard press != nil else {
            forceClickStageChanged(to: stage)
            return
        }
        if forceClick.pressureChanged(toStage: stage) != nil { press?.isForceClick = true }
    }
}
