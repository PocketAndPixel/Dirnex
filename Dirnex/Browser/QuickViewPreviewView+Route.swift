import AppKit

/// Which backend draws a file: the chain `show` hands every file to once the surface is cleared for it.
/// Split out of `QuickViewPreviewView` when the Metadata tab arrived (PLAN.md §M46 ▸ Slice 12) and the class
/// was at SwiftLint's 500-line ceiling. The order is the whole of it, and the comments say why each test
/// comes where it does.
extension QuickViewPreviewView {
    /// Hand `url` to the backend that fits it in `style`. `showsData` says it is a table or a tree to draw,
    /// and `isTable` which of the two.
    func route(_ url: URL?, style: QuickViewRenderStyle, showsData: Bool, isTable: Bool) {
        if let url, Self.isPDF(url) {
            showPDF(url)
        } else if let url, Self.isImage(url) {
            showImage(url)
        } else if let url, showsData, isTable {
            showTable(url)
        } else if let url, showsData {
            showTree(url)
        } else if let url, Self.isRenderableHTML(url), style == .rendered {
            showRenderedHTML(url)
        } else if let url, Self.isRenderableMarkdown(url), style == .rendered {
            showRenderedMarkdown(url)
        } else if let url, Self.isWebArchive(url) {
            showWebArchive(url)
        } else if let url, Self.isRichTextSource(url), style == .rendered {
            showRichText(url)
        } else if let url, Self.isText(url) || Self.dualStyleKind(of: url)?.hasSource == true {
            // HTML and RTF reach the text backend only here, in `.source` — `isText` still refuses
            // both, so that a file which is *only* ever text keeps the one rule it always had. Markdown
            // needs no such exception: `isText` takes it already, which is what made `1` work on a
            // `.md` before this milestone existed. A film or a song offers two styles too, and its first
            // is the player rather than its bytes as text (`hasSource`).
            showText(url)
        } else if let url, Self.isConvertibleDocument(url) {
            showConvertedDocument(url)
        } else if let url, Self.isRichTextDocument(url) {
            showRichText(url)
        } else if let url, Self.isUnclaimed(url) && !Self.isMedia(url)
            || Self.isMistypedSource(url) && !isPlayerShowing(url) {
            // `VERSION`, `.gitignore`, `nginx.conf`: no type says what they are, so their bytes do,
            // and a binary goes on to Quick Look as it did before. A `.ts` reaches the same test from
            // the other side — macOS types it as an MPEG-2 transport stream, and its bytes are what
            // separate the TypeScript file from the video (`isMistypedSource`), unless the player has
            // it up already, handed over from another size (`handOffMedia`). A container macOS leaves
            // untyped (a `.mkv` without VLC) goes straight on to the player (PLAN.md §M42).
            showText(url, refusingPlaceholders: true)
        } else {
            showBinary(url)
        }
    }
}
