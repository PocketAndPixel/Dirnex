import AppKit
import DirnexCore
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Dirnex

/// Quick View's Metadata tab (PLAN.md §M46 ▸ Slice 12): which files offer "1 Media · 2 Metadata", the one
/// choice the four kinds share, and what each tab puts on screen. The words are Get Info's, tested with its
/// tabs; what is pinned here is that they reach Quick View, read-only, and give way to the file itself.
///
/// The app test target inherits the developer's language pin (docs/NOTES.md ▸ Localization), so the
/// claims about English labels are guarded by `readsEnglish`, and every other claim holds in any language.
@Suite("Quick View ▸ the Metadata tab")
@MainActor
struct QuickViewDetailsTests {
    private var readsEnglish: Bool {
        Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true
    }

    // MARK: - Which files

    /// A file with no reader is a negative control for the four that have one: `wav` is a sound Get Info
    /// gives no Audio tab, so Quick View has no Metadata for it either.
    @Test(
        "a film, a song, a picture and a PDF offer Media and Metadata; a folder or a missing file does not"
    )
    func routesDetails() throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let named: [(String, FileDetailsKind)] = [
            ("clip.mkv", .film), ("clip.MP4", .film), ("song.flac", .sound), ("song.m4a", .sound),
            ("photo.png", .photo), ("photo.JPG", .photo), ("paper.pdf", .pdf)
        ]
        for (name, kind) in named {
            let url = try tree.write(name, contents: "x")
            #expect(QuickViewPreviewView.dualStyleKind(of: url) == .details(kind), "\(name)")
            #expect(QuickViewPreviewView.dualStyleKind(of: url) != nil, "\(name)")
        }
        let folder = tree.root.appendingPathComponent("album.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(
            QuickViewPreviewView.dualStyleKind(of: folder) == nil,
            "a folder by a picture's name"
        )
        #expect(
            QuickViewPreviewView.dualStyleKind(of: tree.root.appendingPathComponent("gone.mkv")) == nil
        )
        for name in ["notes.txt", "take.wav", "letter.rtf"] {
            let url = try tree.write(name, contents: "x")
            #expect(QuickViewPreviewView.detailsKind(of: url) == nil, "\(name)")
        }
        #expect(
            QuickViewPreviewView.dualStyleKind(of: try tree.write("read.md", contents: "# x")) == .page
        )
    }

    @Test(
        "one remembered choice for all four, Media first; a PDF's first is called as RTF's document is"
    )
    func styles() {
        let defaults = ScratchDefaults.fresh()
        let preferences = AppPreferences(defaults: defaults)
        let kinds: [FileDetailsKind] = [.film, .sound, .photo, .pdf]
        for kind in kinds {
            #expect(preferences.quickViewRenderStyle(for: .details(kind)) == .source, "\(kind)")
        }
        preferences.setQuickViewRenderStyle(.rendered, for: .details(.photo))
        let later = AppPreferences(defaults: defaults)
        for kind in kinds {
            #expect(later.quickViewRenderStyle(for: .details(kind)) == .rendered, "\(kind)")
        }
        #expect(later.quickViewRenderStyle(for: .page) == .source, "the other families keep theirs")
        #expect(later.quickViewRenderStyle(for: .richText) == .rendered)

        let media = QuickViewRenderStyle.source.headerLabel(for: .details(.film))
        let metadata = QuickViewRenderStyle.rendered.headerLabel(for: .details(.film))
        #expect(media != metadata)
        for kind in [FileDetailsKind.sound, .photo] {
            #expect(QuickViewRenderStyle.source.headerLabel(for: .details(kind)) == media)
        }
        for kind in kinds {
            #expect(QuickViewRenderStyle.rendered.headerLabel(for: .details(kind)) == metadata)
        }
        #expect(
            QuickViewRenderStyle.source.headerLabel(for: .details(.pdf))
                == QuickViewRenderStyle.rendered.headerLabel(for: .richText)
        )
        #expect(
            !QuickViewDualStyleKind.details(.film).hasSource && QuickViewDualStyleKind.page.hasSource
        )
        if readsEnglish {
            #expect([media, metadata] == ["Media", "Metadata"])
        }
    }

    // MARK: - What reaches the screen

    @Test("Metadata on a PDF is its words, read-only and on top, with Get Info as its link")
    func pdfDetails() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("Report.pdf")
        let a4 = CGSize(width: 595.28, height: 841.89)
        try PDFTestDocuments.draw(
            to: url,
            pages: [(a4, true), (a4, false)],
            info: [kCGPDFContextTitle: "Harbour Report", kCGPDFContextAuthor: "A. Writer"]
        )
        let preview = QuickViewDetailsProbe.surface(offersLink: true)
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)

        let text = details.textView.string
        #expect(text.contains("Harbour Report") && text.contains("A. Writer"), "\(text)")
        #expect(!details.textView.isEditable && details.textView.isSelectable)
        #expect(details.link == .show, "Get Info shows a PDF and changes nothing of it")
        #expect(preview.pdfView == nil || preview.pdfSurface?.isHidden == true)
        let hit = try #require(preview.hitTest(NSPoint(x: 400, y: 300)))
        #expect(QuickViewTextPreviewTests.enclosingTextView(of: hit) === details.textView)
        guard case .details = preview.contentTarget else {
            Issue.record("the ⇧-keys scroll the details through the content target")
            return
        }
    }

    @Test("Metadata on a song is its tags and its cover, and Get Info can change it")
    func songDetails() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("song.flac")
        try FileManager.default.copyItem(
            at: QuickViewDetailsProbe.fixture("Sound/lavf-tagged.flac"),
            to: url
        )
        let preview = QuickViewDetailsProbe.surface(offersLink: true)
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)

        let text = details.textView.string
        for value in ["Третий трек", "The Example Ensemble", "Example Album", "ISRC", "XX0000000001"] {
            #expect(text.contains(value), "\(value) missing from \(text)")
        }
        let storage = try #require(details.textView.textStorage)
        var covers = 0
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, _ in
            if value is NSTextAttachment { covers += 1 }
        }
        #expect(covers == 1)
        #expect(details.link == .edit)
    }

    /// The routing trap this slice nearly shipped: the text branch asked "does it offer both styles?",
    /// which a film now does, so Media on a film would have drawn its bytes as text.
    @Test(
        "Metadata on a film is its container and its tracks; Media is the player, never its bytes as text"
    )
    func filmDetails() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("clip.mp4")
        try await QuickViewMediaFixtures.writeMovie(to: url)
        let preview = QuickViewDetailsProbe.surface()
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)

        let text = details.textView.string
        #expect(text.contains("64 × 64"), "\(text)")
        #expect(text.contains(FilmDetailsText.kind(.video)))
        #expect(details.link == nil, "no link where the window has not offered one")
        #expect(preview.mediaView?.isHidden != false)

        try await QuickViewDetailsProbe.settle(preview, showing: url, style: .source)
        #expect(details.isHidden)
        #expect(preview.textSurface?.isHidden != false, "a film's bytes are not text")
        let media = try #require(preview.mediaView)
        #expect(!media.isHidden && media.hasItem)
    }

    @Test("Metadata on a picture reads it again once it changes, and Media shows the picture")
    func pictureDetails() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = tree.root.appendingPathComponent("photo.png")
        try QuickViewDetailsProbe.writePicture(to: url, width: 8, height: 4)
        let preview = QuickViewDetailsProbe.surface(offersLink: true)
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)
        #expect(details.textView.string.contains("8 × 4"))
        #expect(details.link == .edit)

        // Unchanged, the same file in the same style is left as it is: nothing is read again.
        let token = preview.loadToken
        preview.show(url, style: .rendered)
        #expect(preview.loadToken == token)

        // Changed, as Get Info's Save changes it, it is read again.
        try QuickViewDetailsProbe.writePicture(to: url, width: 16, height: 8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)],
            ofItemAtPath: url.path
        )
        _ = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)
        #expect(preview.loadToken != token)
        #expect(details.textView.string.contains("16 × 8"), "\(details.textView.string)")

        try await QuickViewDetailsProbe.settle(preview, showing: url, style: .source)
        #expect(details.isHidden && details.witness == nil)
        #expect(preview.imageView?.isHiddenOrHasHiddenAncestor == false)
    }

    @Test("a file that is not what its name says reads as a note, with no link")
    func unreadable() async throws {
        let tree = try TempDirectory()
        defer { tree.cleanup() }
        let url = try tree.write("broken.pdf", contents: "not a PDF")
        let preview = QuickViewDetailsProbe.surface(offersLink: true)
        let details = try await QuickViewDetailsProbe.show(url, style: .rendered, on: preview)
        #expect(details.textView.string == FileDetailsKind.pdf.failureNote)
        #expect(details.link == nil && details.witness == nil)
    }
}

/// What the Metadata tab's tests share: a surface, a wait for its read, and pictures ImageIO writes.
@MainActor
enum QuickViewDetailsProbe {
    static func surface(
        offersLink: Bool = false,
        follow: (@MainActor () -> Void)? = nil
    ) -> QuickViewPreviewView {
        let view = QuickViewPreviewView(
            backingColor: .textBackgroundColor,
            header: .none,
            findOptions: QuickViewFindOptionsStore.scratch()
        )
        view.detailsActions = QuickViewDetailsActions(offersLink: { offersLink }, follow: follow)
        view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        view.layoutSubtreeIfNeeded()
        return view
    }

    /// Shows `url` in `style` and waits for the surface to say it is on screen. A minute, as the player's
    /// tests wait: a wait *for* something costs nothing when it is met early (docs/NOTES.md ▸ Testing).
    static func settle(_ view: QuickViewPreviewView, showing url: URL, style: QuickViewRenderStyle) async throws {
        view.show(url, style: style)
        try await settleUntil(within: .seconds(60)) { !view.flipGate.isLoading }
        view.layoutSubtreeIfNeeded()
    }

    /// Shows `url` in `style` and returns the details view once its read has landed.
    static func show(
        _ url: URL,
        style: QuickViewRenderStyle,
        on view: QuickViewPreviewView
    ) async throws -> QuickViewDetailsView {
        try await settle(view, showing: url, style: style)
        let details = try #require(view.detailsView)
        #expect(!details.isHidden)
        return details
    }

    static func fixture(_ name: String) -> URL {
        URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "DirnexCore/Tests/DirnexCoreTests/Fixtures/\(name)")
    }

    /// A red PNG `width` × `height`, written by ImageIO.
    static func writePicture(to url: URL, width: Int, height: Int) throws {
        let context = try #require(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
    }
}
