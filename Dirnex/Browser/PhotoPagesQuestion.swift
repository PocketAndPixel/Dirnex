import AppKit

/// What Get Info says of a TIFF of several pages (PLAN.md §M46 ▸ Slice 11; Oleg, 2026-12-19): an edit goes
/// into every page, so the Image tab says so beside the fields, which show the first page, and Save asks
/// before it writes over something a later page says and the first does not.
@MainActor
enum PhotoPagesQuestion {
    /// The Image tab's note above its fields.
    static func note(pages: Int) -> String {
        String(
            localized: "This file has \(pages) pages. The fields show the first, and a change goes into every page.",
            comment: "Get Info's Image tab, above the fields of a TIFF of several pages. %lld is how many. Plural."
        )
    }

    static func title(name: String) -> String {
        String(
            localized: "Change every page of “\(name)”?",
            comment: "Get Info's question before an edit replaces what a TIFF's later pages say. %@ is its name."
        )
    }

    /// `pages` is how many later pages would lose something.
    static func detail(pages: Int) -> String {
        String(
            localized: """
            \(pages) later pages have values of their own in the fields you changed. A change goes into every \
            page, so it replaces them.
            """,
            comment: "Get Info's question before an edit replaces what a TIFF's later pages say. Plural."
        )
    }

    static var batchTitle: String {
        String(
            localized: "Change every page of these photos?",
            comment: "Get Info's question before an edit of several photos replaces what TIFFs' later pages say."
        )
    }

    /// `photos` is how many of the photos have a later page that would lose something.
    static func batchDetail(photos: Int) -> String {
        String(
            localized: """
            \(photos) of the photos have later pages with a date taken or a place of their own. A change goes \
            into every page, so it replaces them.
            """,
            comment: "Get Info's question before an edit of several photos replaces what later pages say. Plural."
        )
    }

    static var change: String {
        String(
            localized: "Change Every Page",
            comment: "Get Info's question about a TIFF's later pages: the button that goes on with the edit."
        )
    }

    /// Asks over `window`; `change` runs on yes, and nothing does on Cancel, which leaves the sheet as it
    /// was.
    static func ask(
        title: String,
        detail: String,
        over window: NSWindow?,
        then change: @escaping () -> Void
    ) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: Self.change)
        alert.addButton(
            withTitle: String(localized: "Cancel", comment: "Button that discards an edit.")
        )
        alert.enableEscapeToCancel()
        let answer: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn { change() }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: answer)
        } else {
            answer(alert.runModal())
        }
    }
}
