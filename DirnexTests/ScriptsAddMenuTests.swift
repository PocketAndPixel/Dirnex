import AppKit
import DirnexCore
import Testing
@testable import Dirnex

/// The Scripts window's **+** menu, chosen from while the window is app-modal, as it always is.
///
/// Nothing in it worked from the day the dialogs stopped being sheets (2026-08-04), and no test
/// failed: the items were well-formed, and only a modal window makes AppKit refuse them. It refuses
/// twice, greying an item out and dropping its action, so being enabled is not enough to go by
/// (docs/NOTES.md ▸ Key equivalents, key monitors and menus).
@Suite("The Scripts window's + menu")
@MainActor
struct ScriptsAddMenuTests {
    /// An organizer with no scripts in it, saving into `saved` rather than into the user's own list.
    @MainActor
    private final class Rig {
        let organizer = UserScriptsOrganizerController()
        private(set) var saved = UserScripts()

        init() {
            organizer.scripts = UserScripts()
            organizer.saveScripts = { [unowned self] in saved = $0 }
        }

        /// Run `body` with the organizer's window up as the app-modal one.
        func whileModal(_ body: () -> Void) {
            let window = NSWindow(contentViewController: organizer)
            window.isReleasedWhenClosed = false
            let session = NSApp.beginModalSession(for: window)
            defer {
                NSApp.endModalSession(session)
                window.orderOut(nil)
            }
            #expect(NSApp.modalWindow === window)
            body()
        }
    }

    /// The menu's items, without the separator.
    private func choices(in menu: NSMenu) -> [NSMenuItem] {
        menu.items.filter { !$0.isSeparatorItem }
    }

    @Test("a blank script and every template can be chosen, and each is saved")
    func everyItemAddsItsScript() {
        let rig = Rig()
        rig.whileModal {
            let menu = rig.organizer.makeAddMenu()
            menu.update()
            let expected = Array(repeating: true, count: UserScriptTemplate.all.count + 1)
            #expect(choices(in: menu).map(\.isEnabled) == expected)
            for item in choices(in: menu) {
                menu.performActionForItem(at: menu.index(of: item))
            }
        }
        let commands = rig.saved.scripts.map(\.command)
        #expect(commands.sorted() == ([""] + UserScriptTemplate.all.map(\.command)).sorted())
    }

    /// What the menu shipped as. Without this the test above could pass because the session refused
    /// nothing. Turning automatic enabling off brings the look back and not the action.
    @Test("the same items aimed at the controller are refused", arguments: [true, false])
    func targetedItemsAreRefused(autoenables: Bool) {
        let rig = Rig()
        rig.whileModal {
            let menu = rig.organizer.makeAddMenu()
            menu.autoenablesItems = autoenables
            for item in choices(in: menu) { item.target = rig.organizer }
            menu.update()
            #expect(Set(choices(in: menu).map(\.isEnabled)) == [!autoenables])
            for item in choices(in: menu) {
                menu.performActionForItem(at: menu.index(of: item))
            }
        }
        #expect(rig.saved.scripts.isEmpty)
    }
}
