import AppKit
import DirnexCore

// The **+** menu of the scripts organizer: a blank script, or one of `DirnexCore`'s ready-made
// templates. Split out of `UserScriptsOrganizerController.swift` so that file stays under
// SwiftLint's `file_length` ceiling (docs/NOTES.md file-splitting).
//
// The button opens a menu rather than adding on click because there is now more than one thing to
// add — the same reason Xcode's and System Settings' **+** buttons do. A template is a *seed*: it
// saves an ordinary, fully editable `UserScript` and is then forgotten, so nothing here has to
// answer for the script afterwards.

extension UserScriptsOrganizerController {
    /// Pop the add menu under the **+** button.
    ///
    /// Anchored at the button's bottom-left corner, so the menu drops away from the list rather than
    /// over the row the user is about to compare against.
    @objc func showAddMenu(_ sender: Any?) {
        makeAddMenu().popUp(
            positioning: nil,
            at: NSPoint(x: 0, y: addButton.bounds.maxY),
            in: addButton
        )
    }

    /// The menu itself, apart from showing it, so a test can choose from it.
    ///
    /// **Its items have no target, and must not get one.** This window is app-modal, and while one is
    /// up AppKit refuses a menu item aimed at a particular object: the item is greyed out, and its
    /// action is dropped even when `autoenablesItems` is off and it looks fine. With no target the
    /// action goes up the modal window's responder chain, which reaches this controller wherever the
    /// focus is (docs/NOTES.md ▸ Key equivalents, key monitors and menus).
    func makeAddMenu() -> NSMenu {
        let menu = NSMenu()
        let blank = NSMenuItem(
            title: String(
                localized: "Blank Script",
                comment: "Scripts organizer + menu: create an empty script rather than one from a template."
            ),
            action: #selector(addBlankScript(_:)),
            keyEquivalent: ""
        )
        menu.addItem(blank)
        menu.addItem(.separator())
        for template in UserScriptTemplate.all {
            let item = NSMenuItem(
                title: LocalizedCatalog.title(for: template),
                action: #selector(addTemplate(_:)),
                keyEquivalent: ""
            )
            // The template rides on the item rather than an index: the menu is rebuilt on every
            // click, and an index would be one reorder of `UserScriptTemplate.all` away from
            // seeding the wrong script.
            item.representedObject = template
            menu.addItem(item)
        }
        return menu
    }

    /// Seed the picked template: a real script, named and keyworded in the user's language, saved
    /// through the same path as a blank one (so a second copy lands as "Copy Paths 2" rather than
    /// silently replacing the first).
    @objc func addTemplate(_ sender: Any?) {
        guard let template = (sender as? NSMenuItem)?.representedObject as? UserScriptTemplate else {
            return
        }
        insert(LocalizedCatalog.script(for: template), renaming: false)
    }
}
