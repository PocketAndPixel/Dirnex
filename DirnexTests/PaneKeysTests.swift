import AppKit
import Testing

@testable import Dirnex

/// What every key does in a file list, read off the calls it makes and the row it leaves the cursor on.
///
/// Written against the list before its keys moved out of `FileTableView` (PLAN.md §M47 Slice 1), and
/// passed there first, so it says what a key did and not what the move made it do. Every key then runs
/// a second time on a view that is no table, which is the point of the move: one definition of a key,
/// for whatever draws the rows.
@MainActor
@Suite("Keys in a file list")
struct PaneKeysTests {
    /// A key press: its code, what it types, and the modifiers held. Arrows, F-keys and the
    /// Home/End/Page cluster carry the function flag as a keyboard's do, and the arrows the keypad's.
    struct Press: Sendable, CustomTestStringConvertible {
        let name: String
        let code: UInt16
        let characters: String
        var flags: NSEvent.ModifierFlags = []
        let calls: [String]

        var testDescription: String { name }

        @MainActor var event: NSEvent {
            get throws {
                try #require(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                    windowNumber: 0, context: nil, characters: characters,
                    charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code
                ))
            }
        }
    }

    nonisolated private static let arrow: NSEvent.ModifierFlags = [.function, .numericPad]

    nonisolated private static func function(_ number: Int) -> String {
        String(UnicodeScalar(NSF1FunctionKey + number - 1)!)
    }

    nonisolated static let presses: [Press] = [
        Press(name: "Return", code: 36, characters: "\r", calls: ["open"]),
        Press(name: "Enter", code: 76, characters: "\u{3}", flags: .numericPad, calls: ["open"]),
        Press(name: "⇧Return", code: 36, characters: "\r", flags: .shift, calls: ["open"]),
        Press(
            name: "⌘Return",
            code: 36,
            characters: "\r",
            flags: .command,
            calls: ["openInOtherPane"]
        ),
        Press(name: "⌥Return", code: 36, characters: "\r", flags: .option, calls: []),
        Press(name: "⌘↓", code: 125, characters: "\u{F701}", flags: .command, calls: ["open"]),
        Press(name: "⌘↑", code: 126, characters: "\u{F700}", flags: .command, calls: ["goToParent"]),
        Press(name: "⌫", code: 51, characters: "\u{7F}", calls: ["backspace"]),
        Press(name: "⌘⌫", code: 51, characters: "\u{7F}", flags: .command, calls: ["trash"]),
        Press(
            name: "⇧⌘⌫",
            code: 51,
            characters: "\u{7F}",
            flags: [.command, .shift],
            calls: ["deletePermanently"]
        ),
        Press(name: "⌘Y", code: 16, characters: "y", flags: .command, calls: ["quickLook"]),
        Press(name: "⌘L", code: 37, characters: "l", flags: .command, calls: ["editPath"]),
        Press(
            name: "⇧⌘N",
            code: 45,
            characters: "N",
            flags: [.command, .shift],
            calls: ["newFolder"]
        ),
        Press(
            name: "F3",
            code: 99,
            characters: function(3),
            flags: .function,
            calls: ["functionKey 3"]
        ),
        Press(name: "⇧F3", code: 99, characters: function(3), flags: [.function, .shift], calls: []),
        Press(name: "Tab", code: 48, characters: "\t", calls: ["switchPanel"]),
        Press(
            name: "Keypad +",
            code: 69,
            characters: "+",
            flags: .numericPad,
            calls: ["selectByPattern"]
        ),
        Press(
            name: "Keypad -",
            code: 78,
            characters: "-",
            flags: .numericPad,
            calls: ["deselectByPattern"]
        ),
        Press(name: "+", code: 24, characters: "+", flags: .shift, calls: ["type +"]),
        Press(name: "Space", code: 49, characters: " ", calls: ["toggleMark"]),
        Press(name: "*", code: 28, characters: "*", flags: .shift, calls: ["invertMarks"]),
        Press(name: "a", code: 0, characters: "a", calls: ["type a"]),
        Press(name: "⇧A", code: 0, characters: "A", flags: .shift, calls: ["type A"]),
        Press(name: "é", code: 14, characters: "é", calls: ["type é"]),
        Press(name: "7", code: 26, characters: "7", calls: ["type 7"]),
        Press(name: "⌃A", code: 0, characters: "a", flags: .control, calls: []),
        Press(
            name: "←",
            code: 123,
            characters: "\u{F702}",
            flags: arrow,
            calls: ["step -1", "collapse"]
        ),
        Press(
            name: "→",
            code: 124,
            characters: "\u{F703}",
            flags: arrow,
            calls: ["step 1", "expand"]
        ),
        Press(name: "↑", code: 126, characters: "\u{F700}", flags: arrow, calls: ["step -1"]),
        Press(name: "↓", code: 125, characters: "\u{F701}", flags: arrow, calls: ["step 1"]),
        Press(
            name: "⇧↓", code: 125, characters: "\u{F701}", flags: arrow.union(.shift),
            calls: ["scroll lineDown", "step 1"]
        ),
        Press(
            name: "⇧→", code: 124, characters: "\u{F703}", flags: arrow.union(.shift),
            calls: ["scroll end", "step 1"]
        ),
        Press(
            name: "⇧Page Up", code: 116, characters: "\u{F72C}", flags: [.function, .shift],
            calls: ["scroll pageUp"]
        )
    ]

    @Test("each key makes its own calls, in order", arguments: presses)
    func calls(press: Press) throws {
        let list = KeyedList()
        list.table.keyDown(with: try press.event)
        #expect(list.recorder.calls == press.calls)
    }

    @Test("each key makes the same calls on a view that is no table", arguments: presses)
    func callsWithoutATable(press: Press) throws {
        let view = PlainSurface()
        view.keyDown(with: try press.event)
        #expect(view.recorder.calls == press.calls)
    }

    @Test("Home, End and the page keys move a view that is no table, by a page of its own")
    func movesWithoutATable() throws {
        let view = PlainSurface()
        view.placeCursor(onRow: 20)
        view.keyDown(with: try Self.move(121))
        #expect(view.cursorRow == 26)
        view.keyDown(with: try Self.move(116))
        #expect(view.cursorRow == 20)
        view.keyDown(with: try Self.move(119))
        #expect(view.cursorRow == 99)
        view.keyDown(with: try Self.move(115))
        #expect(view.cursorRow == 0)
        // Every move brings the row on screen, and the arrows it does not take reach the view.
        #expect(view.scrolledTo == [26, 20, 99, 0])
        view.keyDown(with: try Self.move(125))
        #expect(view.leftToTheView == [125])
    }

    /// The keys that move the cursor, by key code, and the row each leaves it on from row 20 of 100.
    nonisolated static let moves: [UInt16: Int] = [
        115: 0, // Home
        119: 99, // End
        126: 19, // ↑
        125: 21, // ↓
        123: 20, // ←
        124: 20 // →
    ]

    @Test("Home, End and the arrows leave the cursor where a list leaves it", arguments: moves)
    func moves(code: UInt16, row: Int) throws {
        let list = KeyedList(cursor: 20)
        list.table.keyDown(with: try Self.move(code))
        #expect(list.table.selectedRow == row)
    }

    @Test("Page Up and Page Down move by the rows on screen less one, and stop at the ends")
    func pages() throws {
        let list = KeyedList(cursor: 50)
        let page = max(list.table.rows(in: list.table.visibleRect).length - 1, 1)
        // A page of one row would pass for a key that steps by one.
        try #require(page > 3)

        list.table.keyDown(with: try Self.move(121))
        #expect(list.table.selectedRow == 50 + page)
        list.table.keyDown(with: try Self.move(116))
        #expect(list.table.selectedRow == 50)
        for _ in 0..<40 { list.table.keyDown(with: try Self.move(116)) }
        #expect(list.table.selectedRow == 0)
        for _ in 0..<40 { list.table.keyDown(with: try Self.move(121)) }
        #expect(list.table.selectedRow == 99)
    }

    @Test("Home and Page Up stop at the lowest row the cursor may take")
    func theFloor() throws {
        let list = KeyedList(cursor: 3)
        list.recorder.minimumRow = 1
        list.table.keyDown(with: try Self.move(115))
        #expect(list.table.selectedRow == 1)
        list.table.keyDown(with: try Self.move(116))
        #expect(list.table.selectedRow == 1)
    }

    @Test("an arrow Quick View or the tree takes moves nothing")
    func takenArrows() throws {
        let list = KeyedList(cursor: 20)
        list.recorder.takesQuickViewSteps = true
        list.table.keyDown(with: try Self.move(125))
        #expect(list.table.selectedRow == 20)
        #expect(list.recorder.calls == ["step 1"])

        list.recorder.takesQuickViewSteps = false
        list.recorder.takesTreeArrows = true
        list.recorder.calls = []
        list.table.keyDown(with: try Self.move(124))
        #expect(list.recorder.calls == ["step 1", "expand"])
        #expect(list.table.selectedRow == 20)
    }

    @Test("⇧ with an arrow or a page key scrolls a preview that is up, and moves nothing")
    func shiftedKeysScrollAPreview() throws {
        let list = KeyedList(cursor: 20)
        list.recorder.takesQuickViewScrolls = true
        list.table.keyDown(with: try Self.move(125, .shift))
        list.table.keyDown(with: try Self.move(121, .shift))
        #expect(list.recorder.calls == ["scroll lineDown", "scroll pageDown"])
        #expect(list.table.selectedRow == 20)
    }

    @Test("Esc cancels, and Select All marks")
    func actions() {
        let list = KeyedList()
        list.table.cancelOperation(nil)
        list.table.selectAll(nil)
        #expect(list.recorder.calls == ["cancel", "markAll"])
    }

    @Test("the Escape key itself reaches the pane, through the action AppKit makes of it")
    func escapeKey() throws {
        let list = KeyedList()
        // AppKit sends that action through the key window, which a test's window never is.
        let window = TrashlessProbe.window()
        let content = try #require(window.contentView)
        content.addSubview(list.scrollView)
        try #require(window.makeFirstResponder(list.table))
        list.recorder.calls = []
        let escape = try Press(name: "Esc", code: 53, characters: "\u{1B}", calls: []).event
        KeyWindowStandIn.during(window) { list.table.keyDown(with: escape) }
        #expect(list.recorder.calls == ["cancel"])
    }

    private static func move(_ code: UInt16, _ extra: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let characters: [UInt16: String] = [
            115: "\u{F729}", 119: "\u{F72B}", 116: "\u{F72C}", 121: "\u{F72D}",
            123: "\u{F702}", 124: "\u{F703}", 125: "\u{F701}", 126: "\u{F700}"
        ]
        return try Press(
            name: "", code: code, characters: try #require(characters[code]),
            flags: arrow.union(extra), calls: []
        ).event
    }
}

/// A list of 100 rows, ten or so on screen, whose calls are recorded.
@MainActor
private final class KeyedList: NSObject, NSTableViewDataSource {
    let table = FileTableView()
    let recorder = KeyRecorder()
    let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 240))

    init(cursor: Int = 0) {
        super.init()
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name")))
        table.rowHeight = 22
        table.allowsMultipleSelection = false
        table.dataSource = self
        table.inputDelegate = recorder
        scrollView.documentView = table
        table.reloadData()
        scrollView.layoutSubtreeIfNeeded()
        table.selectRowIndexes(IndexSet(integer: cursor), byExtendingSelection: false)
        table.scrollRowToVisible(cursor)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { 100 }
}
