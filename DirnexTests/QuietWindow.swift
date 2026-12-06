import AppKit

/// A test window that does not beep for a key nobody takes.
///
/// A key that falls off the end of the responder chain reaches `noResponder(for:)`, whose default
/// beeps for `keyDown:` (NSResponder.h). That beep is right in the app and AppKit's own, so
/// ``AppSound`` cannot silence it, and a test that shows a key is *not* taken beeped on the Mac running
/// the suite. Measured 2026-12-06 from the system log: with ``AppSound`` in place, the suite's last
/// four beeps were ⌥⌘Return and ⇧⌘Return on the file table (`OpenInOtherPaneTests`) and "a" and
/// ⌘Return on a shortcut pill (`ShortcutRecorderFocusTests`). A test that sends such a key builds its
/// window from this class; `windowedPane` does.
final class QuietWindow: NSWindow {
    override func noResponder(for eventSelector: Selector) {}
}
