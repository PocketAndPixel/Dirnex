import AppKit
import DirnexCore

/// A place this pane was asked to open and is not showing yet. A class for its identity: whoever
/// began one can only end that one, never the one that replaced it.
@MainActor
final class PaneOpening {
    /// What is being opened, as the status line says it.
    let name: String
    /// Whether the wait has gone on long enough to be on screen.
    var isShown: Bool

    init(name: String, isShown: Bool) {
        self.name = name
        self.isShown = isShown
    }
}

/// The status line while something slow is opening: a spinner and "Opening Photos.zip…" where the
/// item count was (asked 2026-12-21). A pane keeps the folder it is leaving on screen until the new
/// listing arrives, which is right for the milliseconds a local folder takes. Reading a big archive's
/// index off a share, or asking an SMB server for its shares, takes seconds, and for those seconds
/// nothing said that the keystroke had been heard.
///
/// One at a time per pane, and tied to `loadToken`: whatever abandons a load (another navigation, a
/// tab switch, a results listing) bumps the token, and that takes the notice down with it. So no such
/// place has to remember to.
extension PanelViewController {
    /// How long a load runs before the pane says so. A local folder lists well inside this, so
    /// walking a disk never flickers the line.
    static let openingNoticeDelay: TimeInterval = 0.3

    /// Put the spinner just before the status line's text, hidden until something slow is opening.
    ///
    /// Pinned to the label from outside the pane's stack rather than stacked with it, so the label is
    /// laid out exactly as without it and the file list above cannot move when it appears. Stacked, the
    /// two shrank the line to the spinner's height (measured 2026-12-21). It is the mini spinner, which
    /// is shorter than the text. A long name gives up the spinner's room while it is on screen, and
    /// only then.
    func installOpeningSpinner(in container: NSView) {
        openingSpinner.style = .spinning
        openingSpinner.controlSize = .mini
        openingSpinner.isHidden = true
        openingSpinner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(openingSpinner)
        openingSpinnerRoom = openingSpinner.leadingAnchor.constraint(
            greaterThanOrEqualTo: container.leadingAnchor,
            constant: 8
        )
        NSLayoutConstraint.activate([
            openingSpinner.trailingAnchor.constraint(
                equalTo: statusLabel.leadingAnchor,
                constant: -4
            ),
            openingSpinner.centerYAnchor.constraint(equalTo: statusLabel.centerYAnchor)
        ])
    }

    /// Start a load of `path`: whatever was in flight is abandoned, and the status line will name
    /// `path` if this takes long enough to notice.
    func beginLoad(of path: VFSPath) -> PaneOpening {
        let isShown = isShowingOpening
        loadToken += 1
        return beginOpening(PanelTab.placeName(for: path), isShown: isShown)
    }

    /// Note that `name` is being opened, abandoning nothing: a connect, whose own navigation starts
    /// once it lands. End it with `endOpening` when the wait is over.
    func beginOpening(_ name: String) -> PaneOpening {
        beginOpening(name, isShown: isShowingOpening)
    }

    /// `isShown` when a notice is on screen already: a connect that lands navigates from inside its
    /// own wait, and the line then changes its name rather than dropping back to the item count for
    /// another delay.
    private func beginOpening(_ name: String, isShown: Bool) -> PaneOpening {
        let opening = PaneOpening(name: name, isShown: isShown)
        pendingOpening = opening
        if isShown {
            updateStatusLine()
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.openingNoticeDelay) { [weak self] in
                self?.showOpening(opening)
            }
        }
        return opening
    }

    /// Whether the status line is saying that something is being opened.
    private var isShowingOpening: Bool { pendingOpening?.isShown ?? false }

    /// Put `opening` on the status line, if the pane is still waiting for it.
    func showOpening(_ opening: PaneOpening) {
        guard pendingOpening === opening, !opening.isShown else { return }
        opening.isShown = true
        updateStatusLine()
    }

    /// `opening` arrived or failed. Nothing happens when something else has replaced it.
    func endOpening(_ opening: PaneOpening) {
        guard pendingOpening === opening else { return }
        abandonOpening()
    }

    /// Stop waiting for whatever this pane is opening. Run by every `loadToken` bump.
    func abandonOpening() {
        guard let opening = pendingOpening else { return }
        pendingOpening = nil
        if opening.isShown { updateStatusLine() }
    }

    /// Draw the status line: its text, and the spinner beside it while something is opening.
    func updateStatusLine() {
        statusLabel.stringValue = statusText()
        let isOpening = isShowingOpening
        guard openingSpinner.isHidden == isOpening else { return }
        openingSpinner.isHidden = !isOpening
        openingSpinnerRoom?.isActive = isOpening
        if isOpening {
            openingSpinner.startAnimation(nil)
        } else {
            openingSpinner.stopAnimation(nil)
        }
    }

    /// The sentence for the notice on screen, or `nil` when there is none. The same key and comment
    /// as F4's (`openInEditor`), so the two stay one translation.
    var openingStatus: String? {
        guard let pendingOpening, isShowingOpening else { return nil }
        return String(
            localized: "Opening \(pendingOpening.name)…",
            comment: "In-progress status while opening a file; %@ is the file name."
        )
    }
}
