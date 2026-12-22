import AppKit
import DirnexCore

/// The app menu, whose About, Hide and Services items are built by hand where the other menus are laid
/// out from the registry. In a file of its own since `MainMenuBuilder` reached SwiftLint's
/// `type_body_length`.
extension MainMenuBuilder {
    /// The Services submenu (PLAN.md §M6), in the app menu where macOS puts it.
    ///
    /// Nothing is added to it here: handing the menu to `NSApp.servicesMenu` is the whole wiring,
    /// and AppKit fills it from the installed Services filtered by what the responder chain says it
    /// can send — which for a file pane is `PanelViewController`'s `validRequestor`/`writeSelection`
    /// answering with the marked files. It is not in the right-click menu because
    /// `NSApp.servicesMenu` is single-valued: a second copy would take the population away from
    /// this one rather than getting its own.
    private static func servicesMenuItem() -> NSMenuItem {
        // AppKit localizes the Services *contents* but not this item's own title — we build it.
        let title = String(
            localized: "Services",
            comment: "App-menu item holding the Services submenu."
        )
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        item.submenu = menu
        NSApp.servicesMenu = menu
        return item
    }

    static func appMenuItem(bindings: KeyBindingStore) -> NSMenuItem {
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        let appName = ProcessInfo.processInfo.processName

        // These four are the standard app-menu items, but we build them ourselves, so nothing
        // localizes them for us — the rest of this menu comes from the (translated) registry.
        appMenu.addItem(
            withTitle: String(
                localized: "About \(appName)",
                comment: "App-menu item opening the About panel; %@ is the app name."
            ),
            action: #selector(AppDelegate.showAbout(_:)),
            keyEquivalent: ""
        )
        appMenu.addItem(.separator())
        // Check for Updates…, then License… and Buy a License… (PLAN.md §M29), which
        // `commandItem` leaves out in a build that shows nothing about licenses.
        let updateItems = ["app.checkForUpdates", "app.license", "app.buyLicense"]
            .compactMap { commandItem(for: $0, bindings: bindings) }
        if !updateItems.isEmpty {
            updateItems.forEach(appMenu.addItem)
            appMenu.addItem(.separator())
        }
        if let settings = commandItem(for: "app.settings", bindings: bindings) {
            appMenu.addItem(settings)
        }
        if let fullDiskAccess = commandItem(for: "app.fullDiskAccess", bindings: bindings) {
            appMenu.addItem(fullDiskAccess)
        }
        if let tour = commandItem(for: "app.showTour", bindings: bindings) {
            appMenu.addItem(tour)
        }
        appMenu.addItem(.separator())
        appMenu.addItem(servicesMenuItem())
        appMenu.addItem(.separator())
        appMenu.addItem(
            withTitle: String(
                localized: "Hide \(appName)",
                comment: "App-menu item that hides the app; %@ is the app name."
            ),
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = appMenu.addItem(
            withTitle: String(
                localized: "Hide Others",
                comment: "App-menu item that hides every other app."
            ),
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        if let quit = commandItem(for: "app.quit", bindings: bindings) { appMenu.addItem(quit) }
        return appMenuItem
    }
}
