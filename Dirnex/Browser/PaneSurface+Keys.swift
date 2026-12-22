import AppKit
import DirnexCore

/// What each key and each press means in a file pane, decoded here for every view that can draw one
/// (PLAN.md §M47 Slice 1).
///
/// A surface's own `keyDown` calls ``takesKey(_:)`` and hands `super` whatever it leaves, and its
/// `mouseDown` calls ``takesPress(_:onRow:)`` the same way. The second view a pane can be drawn in
/// would otherwise start from a copy of all this, and the two would drift one key at a time.
extension PaneSurface {
    // MARK: - Keys

    /// Do what `event` means in a file pane. `false` when it means nothing here and is the view's own:
    /// ↑ and ↓ moving its selection, and every chord the menu or the system may want.
    func takesKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if takesCommandReturn(event) { return true }
        if flags == .command, takesCommandKey(event) { return true }

        if flags == [.command, .shift] {
            if event.keyCode == 51 { // Cmd+Shift+Delete — delete permanently
                inputDelegate?.paneSurfaceDeletePermanently(self)
                return true
            }
            if event.charactersIgnoringModifiers?.lowercased() == "n" { // Cmd+Shift+N — new folder
                inputDelegate?.paneSurfaceNewFolder(self)
                return true
            }
        }

        // A bare function key (F1–F12) the menu didn't already claim: hand it to the function bar.
        // F2/F5–F8 carry menu key-equivalents, so those fire via the menu and never arrive here;
        // only a function key *without* one (F3 View, a user script's binding) reaches this, so
        // there is no double-dispatch. The `fn` layer rides with every F-key, so allow it.
        if flags.subtracting([.function, .numericPad]).isEmpty,
           let number = event.functionKeyNumber,
           inputDelegate?.paneSurface(self, functionKey: number) == true {
            return true
        }

        // Plain keys, plus Shift/keypad/function so uppercase typing and the arrow/
        // navigation cluster still route through here.
        let passthrough: NSEvent.ModifierFlags = [.shift, .numericPad, .function]
        return flags.subtracting(passthrough).isEmpty && takesTypingKey(event)
    }

    /// Cmd+Return, and Cmd+Enter on the keypad: open the row in a new tab of the other pane.
    private func takesCommandReturn(_ event: NSEvent) -> Bool {
        guard event.holdsCommandAlone, event.keyCode == 36 || event.keyCode == 76 else { return false }
        inputDelegate?.paneSurfaceOpenSelectionInOtherPane(self)
        return true
    }

    private func takesCommandKey(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 125: // Cmd+Down — enter the directory, as in Finder
            inputDelegate?.paneSurfaceOpenSelection(self)
            return true
        case 126: // Cmd+Up — go up
            inputDelegate?.paneSurfaceGoToParent(self)
            return true
        case 51: // Cmd+Delete — move to Trash (Finder's shortcut)
            inputDelegate?.paneSurfaceDeleteToTrash(self)
            return true
        default:
            break
        }
        switch event.charactersIgnoringModifiers {
        // Cmd+A (mark all) is handled via the `selectAll:` action so the rename field
        // editor can claim it while editing — see `FileTableView.selectAll(_:)`.
        case "y":
            inputDelegate?.paneSurfaceToggleQuickLook(self)
            return true
        case "l":
            inputDelegate?.paneSurfaceEditPath(self)
            return true
        default:
            return false
        }
    }

    private func takesTypingKey(_ event: NSEvent) -> Bool {
        if takesQuickViewScroll(event) { return true }

        switch event.keyCode {
        case 48: // Tab
            inputDelegate?.paneSurfaceSwitchPanel(self)
            return true
        case 36, 76: // Return, keypad Enter
            inputDelegate?.paneSurfaceOpenSelection(self)
            return true
        case 51: // Delete (Backspace)
            inputDelegate?.paneSurfaceBackspace(self)
            return true
        case 115: // Home
            moveCursor(to: 0)
            return true
        case 119: // End
            moveCursor(to: rowCount - 1)
            return true
        case 116: // Page Up
            moveCursor(by: -pageStep)
            return true
        case 121: // Page Down
            moveCursor(by: pageStep)
            return true
        // Any arrow — Quick View stepping, or tree expansion (PLAN.md §M11, §M15). See `takesArrow`.
        case 123, 124, 125, 126:
            return takesArrow(event)
        case 69: // Keypad + — select by wildcard (TC's gray-plus)
            inputDelegate?.paneSurfaceSelectByPattern(self)
            return true
        case 78: // Keypad - — unselect by wildcard (TC's gray-minus)
            inputDelegate?.paneSurfaceDeselectByPattern(self)
            return true
        default:
            break
        }

        switch event.charactersIgnoringModifiers {
        case " ":
            inputDelegate?.paneSurfaceToggleMarkAndAdvance(self)
            return true
        case "*":
            inputDelegate?.paneSurfaceInvertMarks(self)
            return true
        default:
            return takesTypedCharacter(event)
        }
    }

    /// Handle an arrow key. First offered to a full-size Quick View, which steps to the previous/next
    /// *file* while it covers the list (PLAN.md §M11) — ↑/↓ mean the same as ←/→ there, and left to
    /// `NSTableView` would walk onto the `..` row and preview nothing. Otherwise a bare ←/→ drives
    /// tree expansion (PLAN.md §M15 Slice 4), a no-op that falls through to the view in list mode.
    /// ⇧-arrow and ↑/↓ are left to the view: the first must keep whatever the view does with it, the
    /// latter move the cursor by row. A ⇧-arrow only gets this far with no preview up; with one, it
    /// scrolled the preview in `takesTypingKey` instead. Returns `true` when consumed.
    private func takesArrow(_ event: NSEvent) -> Bool {
        let backwards = event.keyCode == 123 || event.keyCode == 126
        if inputDelegate?.paneSurface(self, stepQuickViewCursorBy: backwards ? -1 : 1) == true {
            return true
        }
        guard !event.modifierFlags.contains(.shift) else { return false }
        switch event.keyCode {
        case 123: return inputDelegate?.paneSurfaceCollapseOrStepOut(self) == true
        case 124: return inputDelegate?.paneSurfaceExpandOrStepIn(self) == true
        default: return false
        }
    }

    /// ⇧ with an arrow, Page Up/Down or Home/End scrolls a Quick View preview, and only while one is
    /// up: with none, each key falls through to what it did before. `true` when it was taken.
    private func takesQuickViewScroll(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.shift),
              let move = QuickViewScroll(shiftedKeyCode: event.keyCode)
        else { return false }
        return inputDelegate?.paneSurface(self, scrollQuickView: move) == true
    }

    /// Route a single printable character into the type-to-filter, excluding control
    /// characters and the 0xF700–0xF8FF function-key range (arrows, F-keys) that AppKit
    /// reports as "characters" but which must reach the view for cursor movement.
    private func takesTypedCharacter(_ event: NSEvent) -> Bool {
        guard let chars = event.characters,
              chars.count == 1,
              let scalar = chars.unicodeScalars.first,
              scalar.value > 0x20,
              scalar.value != 0x7F,
              !(0xF700...0xF8FF).contains(scalar.value) else {
            return false
        }
        inputDelegate?.paneSurface(self, didType: chars)
        return true
    }

    // MARK: - Cursor movement

    /// Move the cursor `delta` rows, clamped at the ends. Internal because the two-finger swipe
    /// (PLAN.md §M11) arrives as a raw scroll event at the window rather than as a key here, and
    /// must land on the same movement ← / → make rather than a second copy of it.
    func moveCursor(by delta: Int) {
        moveCursor(to: cursorRow + delta)
    }

    private func moveCursor(to row: Int) {
        guard rowCount > 0 else { return }
        // Floored rather than clamped at 0: Home and Page Up would otherwise land on `..` under a
        // full-size Quick View, which previews nothing.
        let floor = inputDelegate?.paneSurfaceMinimumCursorRow(self) ?? 0
        let clamped = min(max(row, floor), rowCount - 1)
        placeCursor(onRow: clamped)
        scrollRowToVisible(clamped)
    }

    // MARK: - Presses

    /// Do what a press on `row` (`-1` for empty space) means in a file pane, ahead of the view's own
    /// click. `false` for a plain click on a row, which the view runs itself: the cursor moves there,
    /// and a drag may begin.
    func takesPress(_ event: NSEvent, onRow row: Int) -> Bool {
        // Every press starts unarmed. Only the plain single click left to the view arms.
        forceClick.disarm()

        // Ahead of the Cmd-click below, which would read the second click as another toggle.
        if takesCommandDoubleClick(event, row: row) { return true }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if inputDelegate?.paneSurface(self, didClickRow: row, modifiers: flags) == true { return true }

        // A plain click in the empty area below the last row would make the view clear its
        // selection (it allows an empty one), dropping the cursor highlight and — since
        // the file commands need a cursor/selection — effectively disabling F5/F6/F8. In a Total
        // Commander pane an empty-space click is a no-op, not a deselect: take (or keep) focus for
        // this pane but leave the cursor where it is.
        guard row >= 0 else {
            window?.makeFirstResponder(self)
            return true
        }
        // Not a second click: the double click has already opened the row by the time its pressure
        // events arrive.
        if event.clickCount == 1 { forceClick.arm(row: row) }
        return false
    }

    /// The second click of a Cmd-double-click on `row`, which opens it in a new tab of the other pane.
    /// `true` when the click belongs to one.
    ///
    /// Caught on the press, because a Cmd-click is consumed there and never reaches the view, so
    /// `NSTableView`'s `doubleAction` never fires for one. A third click is swallowed rather than read
    /// as another Cmd-click, which would mark the row just opened.
    private func takesCommandDoubleClick(_ event: NSEvent, row: Int) -> Bool {
        guard event.holdsCommandAlone, event.clickCount >= 2 else { return false }
        if event.clickCount == 2, row >= 0 {
            inputDelegate?.paneSurface(self, didCommandDoubleClickRow: row)
        }
        return true
    }

    /// A press reached pressure `stage`: tell the pane when that makes it a Force Click. A surface
    /// calls it from `pressureChange(with:)`, and the tests call it because no pressure event can be
    /// made.
    func forceClickStageChanged(to stage: Int) {
        guard let row = forceClick.pressureChanged(toStage: stage) else { return }
        inputDelegate?.paneSurface(self, didForceClickRow: row)
    }
}

private extension NSEvent {
    /// The number of the function key this is (F5 → 5), or `nil` when it isn't one — AppKit reports
    /// F-keys as scalars in the contiguous `NSF1FunctionKey…NSF35FunctionKey` range.
    var functionKeyNumber: Int? {
        guard let scalar = charactersIgnoringModifiers?.unicodeScalars.first else { return nil }
        let value = Int(scalar.value)
        guard value >= NSF1FunctionKey, value <= NSF35FunctionKey else { return nil }
        return value - NSF1FunctionKey + 1
    }

    /// ⌘ and none of the other three modifier keys. Read off those four alone, because each key and
    /// lock adds a flag of its own: keypad Enter carries the numeric-pad flag, fn+Return the function
    /// flag, and Caps Lock is on whenever it is lit.
    var holdsCommandAlone: Bool {
        modifierFlags.intersection([.command, .shift, .option, .control]) == .command
    }
}

extension QuickViewScroll {
    /// The move a key asks for when ⇧ is held with it, by key code, or `nil` for any other key.
    ///
    /// ⇧↑ / ⇧↓ step a line and ⇧Page Up / ⇧Page Down a screenful. ⇧← / ⇧→ go to the top and the end,
    /// and so do ⇧Home / ⇧End, because on a laptop those *are* fn⇧← and fn⇧→: left out, the key
    /// beside ⇧Page Down would jump the file cursor to the first file instead.
    init?(shiftedKeyCode keyCode: UInt16) {
        switch keyCode {
        case 126: self = .lineUp // ↑
        case 125: self = .lineDown // ↓
        case 116: self = .pageUp // Page Up
        case 121: self = .pageDown // Page Down
        case 123, 115: self = .top // ←, Home
        case 124, 119: self = .end // →, End
        default: return nil
        }
    }
}
