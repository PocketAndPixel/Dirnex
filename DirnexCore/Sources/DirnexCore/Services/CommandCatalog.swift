import Foundation

/// The registry of every discoverable action, in the order the palette lists them within a
/// category and the menu bar builds them. This is the single source of truth the app joins
/// with AppKit selectors to generate *both* the menu bar and the Cmd+K palette (PLAN.md §M3
/// "palette actions and menu bar generated from one action registry").
///
/// Shortcuts here are the *primary* binding shown to the user. Some commands also answer to
/// a second, Finder-style gesture wired directly in the table's key model (e.g. Move to
/// Trash on ⌘⌫ as well as F8) — those secondary bindings are an app concern and intentionally
/// not modeled here; the registry advertises the one canonical shortcut per command.
public enum CommandCatalog {
    /// Every command, grouped by category in presentation order. The app filters by category
    /// to build each menu and searches the whole list for the palette.
    public static let all: [Command] =
        file + fileLocation + edit + selection + view + sorting + navigation + workspace + window
            + application + help

    /// The command with `id`, or `nil` if unknown — the app's menu builder and palette look
    /// commands up by id to join them with AppKit selectors.
    public static func command(for id: String) -> Command? {
        all.first { $0.id == id }
    }

    /// The commands about licenses (PLAN.md §M29). A build without the licensing switch hides them
    /// everywhere a command can appear: the menu bar, the palette, Settings ▸ Shortcuts, AppleScript
    /// and Shortcuts. They stay in ``all`` so their translations and bindings are checked like any
    /// other command's.
    public static let licensingCommandIDs: Set<String> = ["app.license", "app.buyLicense"]

    /// The commands about reporting a bug (PLAN.md §M30). A build that carries no
    /// `DirnexBugReportURL` hides them everywhere a command can appear, the same way a build without
    /// the licensing switch hides ``licensingCommandIDs``.
    public static let bugReportCommandIDs: Set<String> = ["help.reportBug"]

    // MARK: - File

    private static let file: [Command] = [
        Command(
            id: "file.newTab",
            title: "New Tab",
            category: .file,
            keywords: ["tab"],
            shortcut: CommandShortcut(key: "t", modifiers: .command)
        ),
        Command(
            id: "file.closeTab",
            title: "Close Tab",
            category: .file,
            keywords: ["tab"],
            shortcut: CommandShortcut(key: "w", modifiers: .command)
        ),
        Command(
            id: "file.reopenClosedTab",
            title: "Reopen Closed Tab",
            category: .file,
            keywords: ["tab", "closed", "restore", "undo close", "reopen"],
            shortcut: CommandShortcut(key: "t", modifiers: [.command, .shift])
        ),
        Command(
            id: "file.openWith",
            title: "Open With",
            category: .file,
            keywords: ["open", "application", "app", "launch", "editor", "default"]
        ),
        Command(
            id: "file.share",
            title: "Share…",
            category: .file,
            keywords: ["share", "send", "airdrop", "mail", "message", "sheet"]
        ),
        Command(
            id: "file.attributes",
            title: "Get Info",
            category: .file,
            // Named for the platform, because ⌘I is the gesture a Mac user already has. The
            // keywords carry the Total Commander vocabulary for the same panel ("attributes",
            // "properties") and the words for each thing it shows — someone looking for this is
            // usually after one row of it, and "chmod" or "quarantine" is what they would type.
            keywords: [
                "info", "information", "attributes", "properties", "permissions", "chmod", "mode",
                "owner", "group", "acl", "access control", "flags", "locked", "immutable",
                "quarantine", "xattr", "extended attributes", "metadata"
            ],
            // ⌘I, Finder's own, and the only inspection command with a claim to it.
            shortcut: CommandShortcut(key: "i", modifiers: .command)
        ),
        Command(
            id: "file.contextMenu",
            title: "Show Context Menu",
            category: .file,
            keywords: [
                "context", "contextual", "right-click", "right click", "secondary click", "popup",
                "shift+f10", "menu key"
            ]
            // No shortcut. The keyboard's way in is a lone tap of ⌥ (`OptionTapMenu`), which a
            // `CommandShortcut` cannot describe, and Total Commander's ⇧F10 is left alone because
            // the F-keys are kept for commands. A user who wants a chord can bind one.
        ),
        Command(
            id: "file.copy",
            title: "Copy to Other Panel",
            category: .file,
            keywords: ["f5", "duplicate", "transfer"],
            shortcut: CommandShortcut(key: "F5", modifiers: .function)
        ),
        Command(
            id: "file.move",
            title: "Move to Other Panel",
            category: .file,
            keywords: ["f6", "transfer"],
            shortcut: CommandShortcut(key: "F6", modifiers: .function)
        ),
        // The tree-mode twins of F5/F6. Those two land every marked item flat in the other pane's
        // folder, as drag-and-drop and ⌘V always have; these recreate the folders the marks were
        // found in, relative to the pane's own directory (`TreeSelection.transferGroups`). Outside a
        // tree, or with every mark at the top level, there is nothing to recreate and the pair
        // behaves exactly like F5/F6.
        Command(
            id: "file.copyKeepingFolders",
            title: "Copy to Other Panel, Keeping Folders",
            category: .file,
            keywords: ["shift+f5", "tree", "branch", "structure", "subfolders", "relative paths"],
            // ⇧F5 beside F5. Free — Dirnex has no copy-in-place for it to displace.
            shortcut: CommandShortcut(key: "F5", modifiers: [.function, .shift])
        ),
        Command(
            id: "file.moveKeepingFolders",
            title: "Move to Other Panel, Keeping Folders",
            category: .file,
            keywords: [
                "shift+f6", "tree", "branch", "structure", "subfolders", "relative paths",
                "transfer"
            ],
            // ⇧F6 beside F6, as ⇧F5 sits beside F5. Total Commander renames in place on ⇧F6;
            // Dirnex renames on F2, so the key is free.
            shortcut: CommandShortcut(key: "F6", modifiers: [.function, .shift])
        ),
        Command(
            id: "file.pack",
            title: "Pack…",
            category: .file,
            keywords: ["compress", "archive", "zip", "tar", "alt+f5", "pack"],
            shortcut: CommandShortcut(key: "F5", modifiers: [.function, .option])
        ),
        Command(
            id: "file.archiveNameEncoding",
            title: "Archive Name Encoding…",
            category: .file,
            // The words somebody with this problem would reach for, and most of them are not
            // "encoding": what they are looking at is a row of question marks, so the vocabulary
            // for *that* — mojibake, garbled, unreadable — has to be here beside the technical
            // spelling. The two most common code pages are named because a user who already knows
            // the answer types the number rather than a description of the symptom.
            keywords: [
                "encoding", "charset", "character set", "code page", "codepage", "unicode",
                "utf-8", "cp866", "cp1251", "names", "mojibake", "garbled", "unreadable",
                "cyrillic", "legacy", "zip", "archive"
            ]
            // No shortcut. Every F-key is spoken for, and this is a once-per-archive answer to a
            // question the app cannot work out for itself — the palette and the File menu are the
            // whole of its surface.
        ),
        Command(
            id: "file.export",
            title: "Export…",
            category: .file,
            // The formats by name, since somebody wanting a PDF types "pdf"; "save as" and "print"
            // are what the same wish is called in a document app; "markdown" and "md" because the
            // file under the cursor is one (PLAN.md §M39 ▸ Slice 12).
            keywords: ["export", "html", "pdf", "save as", "print", "convert", "markdown", "md"]
            // No shortcut: the F-key row is full, and turning a document into a page is an
            // occasional act. The palette and the File menu are its surface.
        ),
        Command(
            id: "file.syncDirectories",
            title: "Synchronize Directories…",
            category: .file,
            keywords: ["sync", "synchronize", "compare", "mirror", "diff", "directories", "folders"]
        ),
        Command(
            id: "file.checksumVerify",
            title: "Verify Checksums…",
            category: .file,
            // The primary half of the pair: most people never author a checksum file, they
            // download one next to an ISO and want to know whether the bytes survived. The
            // spellings a user would actually type for that are here — including the file
            // extensions, because the thing under the cursor is usually named `.sha256`.
            keywords: [
                "checksum", "verify", "check", "hash", "sha", "sha256", "md5", "crc", "sfv",
                "integrity", "digest"
            ]
            // No shortcut: the F-key row is full, and this is a deliberate, occasional act rather
            // than something done by reflex. The palette and the File menu are where it belongs.
        ),
        Command(
            id: "file.checksumCreate",
            title: "Create Checksum File…",
            category: .file,
            keywords: [
                "checksum", "create", "hash", "sha", "sha256", "md5", "crc", "sfv", "digest",
                "sign", "manifest"
            ]
        ),
        Command(
            id: "file.compareByContents",
            title: "Compare By Contents…",
            category: .file,
            keywords: ["compare", "diff", "contents", "filemerge", "kaleidoscope", "bbedit"],
            // ⌥F3 as the sibling of F3 "View": F3 looks at the file under the cursor, ⌥F3 looks at
            // it *against* the other pane's. Free — F3 "View" and F4 "Edit" are *bare* keys, and a
            // bare key and a modified one are different key-equivalents.
            shortcut: CommandShortcut(key: "F3", modifiers: [.function, .option])
        ),
        Command(
            id: "file.resolveConflict",
            title: "Resolve Conflict…",
            category: .file,
            keywords: ["git", "merge", "conflict", "unmerged", "three-way", "rebase"]
            // No shortcut: it applies only to a file git has badged U, and the right-click menu
            // offers it first over exactly those rows (PLAN.md §M34 Slice 5).
        ),
        Command(
            id: "file.edit",
            title: "Edit",
            category: .file,
            keywords: ["f4", "editor", "text", "open", "modify", "bbedit", "vs code", "textedit"],
            // F4, the last free key on the Total Commander row (PLAN.md §M11). Dirnex ships no
            // editor of its own — the key hands the cursor file to the one the user already has.
            shortcut: CommandShortcut(key: "F4", modifiers: .function)
        ),
        Command(
            id: "file.editNew",
            title: "Edit File…",
            category: .file,
            keywords: ["f4", "new", "create", "editor", "text", "touch", "empty", "file"],
            // ⇧F4 names the file first: Enter over the prefilled cursor name edits that one, and
            // typing over it creates a new empty file and edits *that* — Total Commander's split.
            shortcut: CommandShortcut(key: "F4", modifiers: [.function, .shift])
        ),
        Command(
            id: "file.manageScripts",
            title: "Manage Scripts…",
            category: .file,
            keywords: [
                "script", "scripts", "automation", "shell", "command", "action", "user", "custom"
            ]
        ),
        Command(
            id: "file.tags",
            title: "Tags…",
            category: .file,
            keywords: ["finder", "tag", "label", "colour", "color", "mark"],
            // ⌃T next to ⌃Q's quick view and ⌃B's size bars — the control layer is where this app's
            // own popups live, and ⌘T is already New Tab.
            shortcut: CommandShortcut(key: "t", modifiers: .control)
        ),
        Command(
            id: "file.rename",
            title: "Rename…",
            category: .file,
            keywords: ["f2"],
            shortcut: CommandShortcut(key: "F2", modifiers: .function)
        ),
        Command(
            id: "file.multiRename",
            title: "Multi-Rename Tool…",
            category: .file,
            keywords: ["batch", "rename", "pattern", "counter", "regex", "mask"],
            shortcut: CommandShortcut(key: "F2", modifiers: [.function, .shift])
        ),
        Command(
            id: "file.newFolder",
            title: "New Folder",
            category: .file,
            keywords: ["f7", "directory", "mkdir", "create"],
            shortcut: CommandShortcut(key: "F7", modifiers: .function)
        ),
        Command(
            id: "file.trash",
            title: "Move to Trash",
            category: .file,
            keywords: ["f8", "delete", "remove"],
            shortcut: CommandShortcut(key: "F8", modifiers: .function)
        ),
        Command(
            id: "file.deletePermanently",
            title: "Delete Immediately…",
            category: .file,
            keywords: ["destroy", "remove", "erase"],
            shortcut: CommandShortcut(key: "F8", modifiers: [.function, .shift])
        ),
        Command(
            id: "file.putBack",
            title: "Put Back",
            category: .file,
            keywords: ["restore", "undelete", "trash", "recover", "original", "undo delete"]
            // No shortcut: it applies in exactly one place — a Trash listing — and every key worth
            // taking for it already means something everywhere else. Finder's ⌘⌫ is "move to
            // Trash" on the rest of the Mac, which is the opposite of this.
        )
    ]
}
