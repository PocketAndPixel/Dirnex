import AppKit
import DirnexCore

/// What the Metadata tab's link does, and whether the file on screen gets one (PLAN.md §M46 ▸ Slice 12).
/// Set by the surface's owner, since only the window knows which row the file is and whether Get Info has a
/// tab for it.
struct QuickViewDetailsActions {
    /// Whether Get Info has the tab for the file being shown: one on this Mac, not a server's file, an
    /// archive's member or a link, which Quick View reads from a copy or through the link. Asked as the
    /// details are read.
    var offersLink: @MainActor () -> Bool = { false }
    /// Opens Get Info on that tab.
    var follow: (@MainActor () -> Void)?
}

/// Quick View's Metadata tab, as one of the surface's backends (PLAN.md §M46 ▸ Slice 12): `2` on a film, a
/// song, a picture or a PDF shows what its headers say, read by the same code as Get Info's tabs.
///
/// The read runs off the main thread, as Get Info's does, so a file on a share never holds the surface.
/// The details of the file before stay up while the next is read, as a table does while the next table
/// loads, and give way to "Reading…" only if the read is slow: a note on every step would flash.
extension QuickViewPreviewView {
    /// How long the details on screen may stand for a file being read before "Reading…" replaces them.
    static let detailsReadingNoteDelay: Duration = .milliseconds(250)

    func showDetails(_ url: URL, kind: FileDetailsKind) {
        let view = ensureDetailsView()
        standDownPDF()
        standDownQuickLook()
        standDownImage()
        standDownText()
        standDownWeb()
        standDownMedia()
        let wasShowing = !view.isHidden && view.witness != nil
        view.isHidden = false
        loadToken += 1
        let token = loadToken
        flipGate.isLoading = true
        if !wasShowing { view.showNote(kind.readingNote) }
        let offersLink = detailsActions.offersLink()
        Task { [weak self, weak view] in
            try? await Task.sleep(for: Self.detailsReadingNoteDelay)
            guard let self, let view, token == loadToken, flipGate.isLoading else { return }
            view.showNote(kind.readingNote)
        }
        Task { [weak self] in
            let result = await BlockingWork.run { () -> Result<QuickViewDetailsRead, any Error> in
                Result { try QuickViewDetailsRead(url: url, kind: kind) }
            }
            guard let self, token == loadToken else { return }
            switch result {
            case let .success(read):
                view.show(
                    QuickViewDetailsText.sections(read),
                    cover: Self.cover(of: read),
                    link: offersLink ? (read.isEditable ? .edit : .show) : nil,
                    witness: read.witness
                )
            case .failure:
                view.showNote(kind.failureNote)
            }
            contentDidLoad()
        }
    }

    /// Whether the details on screen are `url`'s as it was, and it has changed since: Get Info's Save, a
    /// rewrite the queue finished, another app. Asked by `show`, which otherwise skips the file it is
    /// already showing, so the next delivery reads it again.
    func detailsAreStale(_ url: URL?) -> Bool {
        guard let url, url == detailsShownURL, let witness = detailsView?.witness else { return false }
        return ArchiveUndoWitness.current(ofFileAt: url.path) != witness
    }

    func standDownDetails() {
        detailsView?.isHidden = true
        detailsView?.clearDetails()
    }

    /// The file the details on screen are of, while they are up.
    private var detailsShownURL: URL? {
        guard let detailsView, !detailsView.isHidden else { return nil }
        return loadedURL
    }

    /// A song's cover, as a picture that draws.
    private static func cover(of read: QuickViewDetailsRead) -> NSImage? {
        guard case let .sound(_, data?) = read.details, let image = NSImage(data: data), image.isValid else {
            return nil
        }
        return image
    }

    private func ensureDetailsView() -> QuickViewDetailsView {
        if let detailsView { return detailsView }
        let view = QuickViewDetailsView()
        pin(view, inside: content)
        view.onFollowLink = { [weak self] in self?.detailsActions.follow?() }
        detailsView = view
        return view
    }
}
